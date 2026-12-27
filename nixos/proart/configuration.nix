{
  pkgs,
  config,
  lib,
  ...
}:
let
  username = "shiro";
  shared = "${builtins.getEnv "DOTFILES"}/nixos/shared";
in
{
  _module.args = {
    username = username;
  };

  imports = [
    ./hardware-configuration.nix
    "${shared}/general.nix"
    "${shared}/user.nix"

    "${shared}/ime.nix"
    "${shared}/laptop.nix"
    "${shared}/map2.nix"
    "${shared}/music.nix"
    "${shared}/ui-apps.nix"
    "${shared}/wayland-hyprland.nix"

    "${shared}/gaming.nix"
    "${shared}/discord.nix"
  ];

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  services.map2 = {
    enable = true;
    wheel = ./map2-3.0.0-cp310-abi3-manylinux_2_34_x86_64.whl;
    wheelVersion = "3.0.0";
    mappingScript = "/home/${username}/project/mappings/main/proart.py";
  };

  boot.kernelPackages = pkgs.linuxKernel.packages.linux_xanmod_stable;
  # cap the ZFS ARC (default is ~all RAM, which OOM-killed the system under heavy writes)
  boot.extraModprobeConfig = "options zfs zfs_arc_max=17179869184";
  networking.hostId = "4199706c";

  # services.ollama = {
  #   enable = true;
  #   environmentVariables = {
  #     OLLAMA_NUM_PARALLEL = "4";
  #     OLLAMA_MAX_LOADED_MODELS = "1";
  #   };
  #   package = pkgs.ollama-cuda;
  # };

  services.sanoid = {
    enable = true;
    templates = {
      "default" = {
        hourly = 24;
        daily = 7;
        weekly = 7;
        monthly = 4;
        autosnap = true;
        autoprune = true;
      };
    };
    datasets = {
      "storage/home" = {
        useTemplate = [ "default" ];
      };
    };
  };

  # transcribe on the RTX 5070 when plugged in, on the Radeon 890M on battery
  # so the dGPU can stay suspended (see shared/hyprwhspr.nix)
  custom.hyprwhspr.backend = "whisper-vulkan";
  custom.hyprwhspr.whisperServer.powerSwitching = {
    acDriver = "/run/opengl-driver/share/vulkan/icd.d/nvidia_icd.json";
    batteryDriver = "/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json";
  };

  # Hyprland renders on the Radeon 890M only, so the dGPU can suspend; apps use it via
  # nvidia-offload. HDMI and one DP output are wired to the dGPU, so they need
  # `enable-external-monitors` (lasts until reboot).
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card*", ENV{ID_PATH}=="pci-0000:65:00.0", SYMLINK+="dri/amd-igpu"
    SUBSYSTEM=="drm", KERNEL=="card*", ENV{ID_PATH}=="pci-0000:64:00.0", SYMLINK+="dri/nvidia-dgpu"
    # the dGPU's HDMI audio function defaults to always-on, which keeps the whole card awake
    ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x040300", ATTR{power/control}="auto"
  '';

  services.greetd.settings =
    let
      session = pkgs.writeShellScript "hyprland-session" ''
        if [ -e /dev/dri/amd-igpu ]; then
          export AQ_DRM_DEVICES=/dev/dri/amd-igpu
          flag="$HOME/.local/state/external-monitors"
          if [ -e /dev/dri/nvidia-dgpu ] && [ -r "$flag" ] &&
            [ "$(< "$flag")" = "$(< /proc/sys/kernel/random/boot_id)" ]; then
            AQ_DRM_DEVICES+=:/dev/dri/nvidia-dgpu
          fi
        fi
        exec ${config.programs.hyprland.package}/bin/start-hyprland > /dev/null
      '';
    in
    {
      initial_session.command = lib.mkForce "${session}";
      default_session.command = lib.mkForce "${session}";
    };

  home-manager.users.${username}.home.file."bin/enable-external-monitors" = {
    executable = true;
    text = ''
      #!/usr/bin/env bash
      # use the dGPU outputs in Hyprland sessions started from now until reboot
      set -e
      mkdir -p "$HOME/.local/state"
      cat /proc/sys/kernel/random/boot_id > "$HOME/.local/state/external-monitors"
      echo "External monitors enabled until reboot. Log out and back in to apply."
    '';
  };

  # nvidia stuff
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    open = true;
    nvidiaSettings = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;

    powerManagement.enable = true; # Required for fine-grained
    powerManagement.finegrained = true; # Enabled for power saving

    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true; # Adds 'nvidia-offload' command
      };
      # Bus IDs
      amdgpuBusId = "PCI:0:65:0"; # Integrated AMD GPU
      nvidiaBusId = "PCI:0:64:0";
    };
  };

  # asusctl
  services.asusd.enable = true;
  systemd.tmpfiles.rules = [ "d /etc/asusd 0755 root root -" ];

  boot.loader = {
    grub = {
      enable = true;
      device = "nodev";
      efiSupport = true;
      gfxmodeEfi = "2880x1800";
    };
    efi.canTouchEfiVariables = true;
  };

  networking.hostName = "shiro-proart";

  nix.settings = {
    substituters = [
      "https://cache.soopy.moe"
      "https://hyprland.cachix.org"
      "https://nix-community.cachix.org"
      "https://nix-gaming.cachix.org"
      "https://chaotic-nyx.cachix.org"
      "https://ezkea.cachix.org"
    ];
    trusted-public-keys = [
      "cache.soopy.moe-1:0RZVsQeR+GOh0VQI9rvnHz55nVXkFardDqfm4+afjPo="
      "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
      "nyx.chaotic.cx-1:HfnXSw4pj95iI/n17rIDy40agHj12WfF+Gqk6SonIT8="
      "chaotic-nyx.cachix.org-1:HfnXSw4pj95iI/n17rIDy40agHj12WfF+Gqk6SonIT8="
      "ezkea.cachix.org-1:ioBmUbJTZIKsHmWWXPe1FSFbeVe+afhfgqgTSNd34eI="
    ];
  };

  environment.sessionVariables = {
    # make electron use wayland
    NIXOS_OZONE_WL = "1";
    LOCAL_CONFIG_DIR = "/home/${username}/.local/config";
    XKB_CONFIG_ROOT = "${pkgs.xkeyboard_config}/share/X11/xkb";
  };

  environment.systemPackages = with pkgs; [
    cloudflared # cloudflare tunnels
  ];

  services.syncthing = {
    enable = true;
    user = username;
    group = "users";
    openDefaultPorts = true;
    dataDir = "/home/${username}";
    configDir = "/home/${username}/.config/syncthing";
    # guiAddress = "0.0.0.0:8384";
    settings = {
      devices = {
        "homebox" = {
          id = "HDV7UR5-FLO23CH-WA2X7XR-CGD5KD6-QCTVNB7-BUPV2WM-LGWFTOH-UIPAMQ4";
        };
      };
      folders = {
        "wiki" = {
          path = "/home/${username}/wiki";
          devices = [ "homebox" ];
        };
        "cache" = {
          path = "/home/${username}/cache";
          devices = [ "homebox" ];
        };
        "pictures" = {
          path = "/home/${username}/pictures";
          devices = [ "homebox" ];
        };
      };
    };
  };
  # Don't create default ~/Sync folder
  systemd.services.syncthing.environment.STNODEFAULTFOLDER = "true";

  networking.firewall.enable = false;
  networking.extraHosts = ''
    127.0.0.1 mac
  '';

  networking.nameservers = [
    "9.9.9.9"
    "149.112.112.112"
    "2620:fe::fe"
    "2620:fe::9"
  ];

  system.stateVersion = "24.05";
}
