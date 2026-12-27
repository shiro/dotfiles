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

  # llama.cpp >= 1.2.0 (whisper.cpp is built against its ggml) downloads shaderc while
  # building the Vulkan backend, which fails in the sandbox; hand it the sources instead
  shadercSource = pkgs.runCommand "shaderc-source" { } ''
    cp -r ${pkgs.shaderc.src} $out
    chmod -R u+w $out
    mkdir -p $out/third_party
    cp -r ${pkgs.glslang.src} $out/third_party/glslang
    cp -r ${pkgs.spirv-tools.src} $out/third_party/spirv-tools
    cp -r ${pkgs.spirv-headers.src} $out/third_party/spirv-headers
  '';
  whisperCpp = pkgs.whisper-cpp.override (
    {
      vulkanSupport = true;
    }
    // lib.optionalAttrs (lib.versionAtLeast pkgs.llama-cpp.version "1.2.0") {
      llama-cpp = pkgs.llama-cpp.overrideAttrs (old: {
        nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.python3 ];
        cmakeFlags = old.cmakeFlags ++ [
          (lib.cmakeFeature "GGML_VULKAN_SHADERC_SOURCE_DIR" "${shadercSource}")
        ];
      });
    }
  );

  serverCommand = lib.escapeShellArgs [
    "${whisperCpp}/bin/whisper-server"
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

  switching = cfg.whisperServer.powerSwitching;

  # succeeds when a mains adapter is plugged in
  onAC = pkgs.writeShellScript "on-ac-power" ''
    for supply in /sys/class/power_supply/*; do
      if [ "$(< "$supply/type")" = Mains ] && [ "$(< "$supply/online")" = 1 ]; then
        exit 0
      fi
    done
    exit 1
  '';

  # only expose one Vulkan driver, so the unused GPU is never woken up
  switchingServer = pkgs.writeShellScript "whisper-server-by-power" ''
    if ${onAC}; then
      export VK_DRIVER_FILES=${switching.acDriver}
    else
      export VK_DRIVER_FILES=${switching.batteryDriver}
    fi
    exec ${serverCommand}
  '';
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
      powerSwitching = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.submodule {
            options = {
              acDriver = lib.mkOption {
                type = lib.types.str;
                description = "Vulkan ICD file of the GPU to use on mains power.";
              };
              batteryDriver = lib.mkOption {
                type = lib.types.str;
                description = "Vulkan ICD file of the GPU to use on battery.";
              };
            };
          }
        );
        default = null;
        description = "Restart the server on another GPU when the power source changes.";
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
      # Vulkan ICDs (RADV, NVIDIA) are installed under /run/opengl-driver
      environment.XDG_DATA_DIRS = "/run/opengl-driver/share";
      serviceConfig = {
        ExecStart = if switching == null then serverCommand else "${switchingServer}";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    systemd.user.services.whisper-server-power = lib.mkIf (gpu && switching != null) {
      description = "Move whisper.cpp server between GPUs on power source changes";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      path = [
        pkgs.systemd
        pkgs.coreutils
      ];
      script = ''
        state() { if ${onAC}; then echo ac; else echo battery; fi; }
        last=$(state)
        udevadm monitor --udev --subsystem-match=power_supply | while read -r _; do
          sleep 1
          now=$(state)
          if [ "$now" != "$last" ]; then
            last=$now
            systemctl --user try-restart whisper-server.service
          fi
        done
      '';
      serviceConfig.Restart = "on-failure";
    };
  };
}
