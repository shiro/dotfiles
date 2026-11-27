{
  lib,
  pkgs,
  username,
  inputs,
  ...
}:
{
  # hyprwhspr speech-to-text, only on hosts whose flake has the `hyprwhspr` input
  imports = lib.optionals (inputs ? hyprwhspr) [
    inputs.hyprwhspr.nixosModules.default
    (
      { pkgs, ... }:
      {
        services.hyprwhspr = {
          enable = true;
          users = [ username ];
          # upstream builds whisper.cpp with no SIMD (GGML_NATIVE=OFF only), making
          # transcription ~10x slower; enable x86-64-v3 instructions (AVX2/FMA/F16C)
          package = inputs.hyprwhspr.packages.${pkgs.stdenv.hostPlatform.system}.default.override (old: {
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

  # Backup the entire config directory
  environment.etc."nixos-config".source = ./..;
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
    trusted-users = [
      "root"
      username
    ];
    experimental-features = [
      "nix-command"
      "flakes"
    ];
  };
  nixpkgs.config.allowUnfree = true;

  console.useXkbConfig = true;

  security.sudo.wheelNeedsPassword = false;
  security.rtkit.enable = true;

  # time.timeZone = "Asia/Tokyo";
  services.timesyncd.enable = true;
  services.automatic-timezoned.enable = true;

  # i18n.supportedLocales = [ "ja_JP.UTF-8/UTF-8" ];
  i18n.defaultLocale = "en_US.UTF-8";

  networking.networkmanager.enable = true;
  # Per-machine /etc/hosts entries from ~/.local/config/hosts (hosts file
  # syntax), read at build time (needs --impure); skipped when missing.
  networking.extraHosts =
    let
      localHosts = "/home/${username}/.local/config/hosts";
    in
    lib.optionalString (builtins.pathExists localHosts) (builtins.readFile localHosts);

  environment.sessionVariables = {
    LOCAL_CONFIG_DIR = "/home/${username}/.local/config";
    NIXPKGS_ALLOW_UNFREE = "1";
  };

  programs.zsh.enable = true;
  users.defaultUserShell = pkgs.zsh;

  programs.neovim.enable = true;
  programs.neovim.defaultEditor = true;
  programs.neovim.vimAlias = true;

  programs.git.enable = true;

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.X11Forwarding = true;
  programs.ssh.forwardX11 = true;
  programs.ssh.setXAuthLocation = true;

  systemd.services.syncthing.environment.STNODEFAULTFOLDER = "true"; # Don't create default ~/Sync folder

  users.users.${username}.packages =
    with pkgs;
    [
      inputs.cached-nix-shell.packages.${pkgs.system}.default # quicker nix shells
      nix-tree # TUI for browsing nix derivations
      borgbackup # backups
      hub # github CLI
      gh # github CLI
      git-absorb # amend commits through history
      opencode # AI coding
      claude-code # AI coding
      jq # work with JSON
      aichat # ai chat
      killall # useful command utility
      phrase-cli # translation platform
      unzip # unpack a bunch of formats
      dex # desktop entries
      nsxiv # image viewer
      imagemagick # image processing
      moreutils # useful command line utils like 'vipe'
      bottom # process viewer
      ripgrep # full text search
      yazi # file browser
      file # MIME detection (used by yazi and xdg-open)
      fzf # TUI for selecting options
      cliphist # store and manipulate clipboard history
      rclone # copy files
      rsync # copy files
      pmutils # power management
      zathura # PDF browser
      tmux # multiplexer
      wget # download files from terminal
      wakeonlan # send Wake-on-LAN magic packets
      diff-so-fancy # nicer git diffs
      nodejs_22 # node
      pnpm # node package manager
      yarn # node package manager
      dragon-drop # drag and drop
      p7zip # various archives (iso, etc.)
    ]
    ++ (lib.optionals (!pkgs.stdenv.isAarch64 && !pkgs.stdenv.isAarch32) [
      rar # rar archives (not available on ARM platforms)
    ])
    ++ [
      zip # zip archives
      exiftool # image processing
      awscli2 # AWS CLI v2

      xrandr # set X11 display settings
      xkbcomp
      xkbutils

      # vim deps
      lua51Packages.rocks-nvim
      lua51Packages.lua
      stylua
      lua-language-server
      tree-sitter
      nil # nix language server
      highlight
      gnumake
      gcc

      black # python formatter
    ];

  home-manager.users.${username} = {
    programs.gh = {
      enable = true;
      extensions = [ ];
    };
  };
}
