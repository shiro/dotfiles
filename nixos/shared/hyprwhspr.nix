{
  config,
  lib,
  pkgs,
  username,
  inputs,
  ...
}:
let
  cfg = config.custom.hyprwhspr;
  enabled = inputs ? hyprwhspr;
  gpu = cfg.backend == "whisper-vulkan";
  url = "http://127.0.0.1:${toString cfg.whisperServer.port}/inference";
in
{
  options.custom.hyprwhspr = {
    backend = lib.mkOption {
      type = lib.types.enum [
        "cpu"
        "whisper-vulkan"
      ];
      default = "cpu";
      description = ''
        Transcription backend for hyprwhspr.
        `cpu`: in-process whisper.cpp (small.en, AVX2 build).
        `whisper-vulkan`: a local whisper.cpp server running on the GPU through Vulkan,
        used by hyprwhspr via its rest-api backend.
      '';
    };
    whisperServer = {
      port = lib.mkOption {
        type = lib.types.port;
        default = 8178;
        description = "Port of the local whisper.cpp server (loopback only).";
      };
      model = lib.mkOption {
        type = lib.types.path;
        default = pkgs.fetchurl {
          url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.en-q5_0.bin";
          hash = "sha256-dnM+Jq2P4celv3UxqdQZF7KtwPIPLk9VMWiKjGzYjrA=";
        };
        defaultText = "ggml-medium.en-q5_0.bin";
        description = "ggml model file served by the whisper.cpp server.";
      };
      threads = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4;
        description = "CPU threads for the parts of inference that stay on the CPU.";
      };
    };
  };

  # hyprwhspr speech-to-text, only on hosts whose flake has the `hyprwhspr` input
  imports = lib.optionals enabled [
    inputs.hyprwhspr.nixosModules.default
    (
      { config, ... }:
      {
      services.hyprwhspr = {
        enable = true;
        users = [ username ];
        # upstream builds whisper.cpp with no SIMD (GGML_NATIVE=OFF only), making
        # transcription ~10x slower; enable x86-64-v3 instructions (AVX2/FMA/F16C)
        package = inputs.hyprwhspr.packages.${pkgs.stdenv.hostPlatform.system}.default.override (old: {
          # the Nix package only allows its packaged backends; the REST client is
          # plain Python already in the package, so just allow-list it for the GPU server
          backends =
            old.backends
            // lib.optionalAttrs (config.custom.hyprwhspr.backend == "whisper-vulkan") {
              rest-api = {
                description = "a REST API client";
                runtime = null;
                python = ps: [ ];
                wrapperArgs = [ ];
              };
            };
          extraBackends = lib.optional (config.custom.hyprwhspr.backend == "whisper-vulkan") "rest-api";
          callPackage =
            fn: args:
            let
              drv = old.callPackage fn args;
            in
            if (drv.pname or "") == "pywhispercpp" then
              drv.overridePythonAttrs (prev: {
                env = prev.env // {
                  CMAKE_ARGS =
                    prev.env.CMAKE_ARGS
                    + " -DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON";
                };
              })
            else
              drv;
        });
      };
      }
    )
  ];

  config = lib.mkIf enabled {
    # config/hyprwhspr/config.json references these (`${VAR}` is expanded by hyprwhspr
    # at read time), so the shared dotfile stays identical on every host.
    # Set both for the service and for login shells (CLI like `hyprwhspr model ...`).
    environment.sessionVariables = {
      HYPRWHSPR_BACKEND = if gpu then "rest-api" else "cpu";
      HYPRWHSPR_REST_URL = url;
    };
    systemd.user.services.hyprwhspr = {
      environment = {
        HYPRWHSPR_BACKEND = if gpu then "rest-api" else "cpu";
        HYPRWHSPR_REST_URL = url;
      };
      after = lib.optional gpu "whisper-server.service";
      wants = lib.optional gpu "whisper-server.service";
    };

    # GPU whisper.cpp server, loaded once and kept warm (models stay in VRAM)
    systemd.user.services.whisper-server = lib.mkIf gpu {
      description = "whisper.cpp server (Vulkan)";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      # Vulkan ICDs (RADV etc.) are installed under /run/opengl-driver
      environment.XDG_DATA_DIRS = "/run/opengl-driver/share";
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          "${pkgs.whisper-cpp.override { vulkanSupport = true; }}/bin/whisper-server"
          "--model"
          "${cfg.whisperServer.model}"
          "--host"
          "127.0.0.1"
          "--port"
          (toString cfg.whisperServer.port)
          "--threads"
          (toString cfg.whisperServer.threads)
          "--language"
          "en"
        ];
        Restart = "on-failure";
        RestartSec = 2;
      };
    };
  };
}
