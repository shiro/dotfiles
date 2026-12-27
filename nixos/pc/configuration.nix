{
  pkgs,
  lib,
  ...
}:
let
  username = "shiro";
  shared = "${builtins.getEnv "PWD"}/../shared";
in
{
  _module.args = {
    username = username;
  };

  imports = [
    ./hardware-configuration.nix

    "${shared}/general.nix"
    "${shared}/user.nix"

    "${shared}/ai.nix"
    "${shared}/discord.nix"
    "${shared}/docker.nix"
    "${shared}/fujipod-ci.nix"
    "${shared}/gaming.nix"
    "${shared}/ime.nix"
    "${shared}/laptop.nix"
    "${shared}/map2.nix"
    "${shared}/music.nix"
    "${shared}/ui-apps.nix"
    "${shared}/wayland-hyprland.nix"
  ];

  boot.kernelPackages = pkgs.linuxKernel.packages.linux_xanmod_stable;

  # dictation on the GPU (whisper.cpp + Vulkan); other hosts default to CPU
  custom.hyprwhspr.backend = "whisper-vulkan";

  hardware.bluetooth.enable = true;
  hardware.amdgpu.opencl.enable = true;

  boot.loader = {
    grub = {
      enable = true;
      device = "nodev";
      efiSupport = true;
      gfxmodeEfi = "3840x2160";
    };
    efi.canTouchEfiVariables = true;
  };

  # hardware.graphics = {
  #   extraPackages = with pkgs; [
  #     rocmPackages.rocminfo
  #     rocmPackages.rocm-smi
  #   ];
  # };
  #
  # services.ollama = {
  #   enable = true;
  #   package = pkgs.ollama-rocm;
  #
  #   environmentVariables = {
  #     LLAMA_ARG_CPU_MOE = "1";
  #     LLAMA_ARG_N_CPU_MOE = "40";
  #     LLAMA_ARG_FLASH_ATTN = "1";
  #     LLAMA_ARG_NO_MMAP = "1";
  #   };
  # };

  services.map2 = {
    enable = true;
    mappingScript = "/home/shiro/mappings/main/pc.py";
  };

  networking.hostName = "shiro-main";
  networking.hostId = "37738740";
  # Wake-on-LAN (magic packet) on the wired NIC; also needs ErP disabled in BIOS
  networking.interfaces.enp7s0.wakeOnLan.enable = true;
  programs.figma-linux-next.enable = true;

  userPackages =
    with pkgs;
    pkgs.lib.mkAfter [
      darktable # image editing
      go # golang
      awscli2
      opencode # OpenCode coding agent
    ];

  environment.systemPackages = with pkgs; [
    # davinci-resolve
    xkeyboard_config # TODO move or remove
    cloudflared # cloudflare tunnels
    bluez # bluetooth
    # figma-linux
  ];

  # Disable sanoid since we're not using ZFS
  # services.sanoid.enable = false;

  services.syncthing = {
    enable = true;
    user = "shiro";
    group = "users";
    openDefaultPorts = true;
    dataDir = "/home/shiro";
    configDir = "/home/shiro/.config/syncthing";
    guiAddress = "0.0.0.0:8384";
    settings.gui = {
      user = "shiro";
      password = "verysecret";
    };
    settings = {
      devices = {
        "homebox" = {
          id = "HDV7UR5-FLO23CH-WA2X7XR-CGD5KD6-QCTVNB7-BUPV2WM-LGWFTOH-UIPAMQ4";
        };
      };
      folders = {
        "wiki" = {
          path = "/home/shiro/wiki";
          devices = [ "homebox" ];
        };
        "cache" = {
          path = "/home/shiro/cache";
          devices = [ "homebox" ];
        };
        "pictures" = {
          path = "/home/shiro/pictures";
          devices = [ "homebox" ];
        };
      };
    };
  };
  networking.firewall.allowedTCPPorts = [ 8384 ];

  # --- Slow-HDD /home tuning ---------------------------------------------------
  # BFQ on rotational disks so interactive reads (Firefox, shells) are not
  # starved by background scans.
  boot.kernelModules = [ "bfq" ];
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq"
  '';

  # Background jobs yield the disk to interactive apps.
  systemd.services.syncthing.serviceConfig = {
    IOSchedulingClass = "idle";
    Nice = 10;
  };
  systemd.services.github-runner-fujipod.serviceConfig = {
    IOSchedulingClass = "idle";
    Nice = 10;
  };
  systemd.services.systemd-tmpfiles-clean.serviceConfig = {
    IOSchedulingClass = "idle";
    Nice = 19;
  };
  # Playback must not stall, so mpd gets the lowest best-effort priority, not idle.
  systemd.user.services.mpd.serviceConfig = {
    IOSchedulingClass = "best-effort";
    IOSchedulingPriority = 7;
  };

  # syncthing-init (declarative config merge) retries for ~4 min while syncthing
  # restarts its API; as a oneshot that held up graphical.target for the whole time.
  # Run it in the background instead.
  systemd.services.syncthing-init.serviceConfig = {
    Type = lib.mkForce "simple";
    IOSchedulingClass = "idle";
    Nice = 10;
  };

  # Firefox disk cache in RAM (94 GB): no random cache writes to the HDD.
  programs.firefox.preferences."browser.cache.disk.parent_directory" = "/dev/shm/firefox-cache";

  networking.extraHosts = ''
    127.0.0.1 pc
    192.168.1.200 homebox
    192.168.1.201 proart
  '';

  system.stateVersion = "25.11";
}
