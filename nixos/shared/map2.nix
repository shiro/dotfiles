{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.services.map2;
  hyprland_pkg = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
  map2_wheel = pkgs.python313.pkgs.buildPythonPackage {
    version = cfg.wheelVersion;
    pname = "map2";
    format = "wheel";
    src = cfg.wheel;
  };

  # CFFI wrapper (module `hidapi`) used by pydualsense; dlopens libhidapi at runtime
  hidapi_usb = pkgs.python313.pkgs.buildPythonPackage {
    pname = "hidapi-usb";
    version = "0.3.1";
    format = "setuptools";
    src = pkgs.fetchurl {
      url = "https://files.pythonhosted.org/packages/source/h/hidapi-usb/hidapi-usb-0.3.1.tar.gz";
      sha256 = "04ycd3wi0kpajh0anrijhf56hgxp6iwmcmf35bnc9diaji2byzj4";
    };
    propagatedBuildInputs = [ pkgs.python313.pkgs.cffi ];
    doCheck = false;
  };

  python_map2_pkg = pkgs.python313.withPackages (
    python-pkgs: with python-pkgs; [
      pip
      map2_wheel
      hidapi_usb
      opencv4
      numpy
      requests
    ]
  );

in
{
  options.services.map2 = {
    enable = lib.mkEnableOption "map2 service";

    wheel = lib.mkOption {
      type = lib.types.path;
      default = ./map2-2.1.1-cp313-cp313-manylinux_2_39_x86_64.whl;
      description = "map2 wheel to install";
    };

    wheelVersion = lib.mkOption {
      type = lib.types.str;
      default = "2.1.1";
      description = "Version of the map2 wheel";
    };

    mappingScript = lib.mkOption {
      type = lib.types.str;
      default = "/home/shiro/project/mappings/main/macbook2018.py";
      description = "Path to the mapping script to execute";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.sessionVariables = {
      XKB_CONFIG_ROOT = "${pkgs.xkeyboard_config}/share/X11/xkb";
    };

    # Also write to environment.d so systemd user sessions (started by greetd/Hyprland) get it
    environment.etc."environment.d/90-map2-xkb.conf".text = ''
      XKB_CONFIG_ROOT=${pkgs.xkeyboard_config}/share/X11/xkb
    '';

    systemd.user.services.map2 = {
      enable = true;
      wantedBy = [ "xsession.target" ];
      partOf = [ "graphical-session.target" ];
      path = with pkgs; [
        python_map2_pkg
        hyprland_pkg
        zsh
        evtest
        procps
        sudo
        libnotify
        grim
        ydotool
        wl-clipboard

        xkbcomp
        xkbutils
        libxkbcommon
        xkeyboard-config
      ];

      environment = {
        XKB_CONFIG_ROOT = "${pkgs.xkeyboard_config}/share/X11/xkb";
        LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.hidapi pkgs.libusb1 pkgs.udev ];
      };

      serviceConfig = {
        ExecStart = "${python_map2_pkg}/bin/python ${cfg.mappingScript}";
        Restart = "always";
        RestartSec = "5s";
      };
    };

    environment.systemPackages = with pkgs; [
      python_map2_pkg
    ];

    services.udev.extraRules = ''
      KERNEL=="uinput", MODE="0660", GROUP="input"
      SUBSYSTEM=="hidraw", KERNEL=="hidraw*", MODE="0660", GROUP="input"
    '';
  };
}
