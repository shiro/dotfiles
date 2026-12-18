{
  inputs,
  lib,
  pkgs,
  username,
  config,
  ...
}:
{
  options.userPackages = lib.mkOption {
    type = lib.types.listOf lib.types.package;
    default = [ ];
    description = "Additional packages to install for the user";
  };

  config.users.users.${username} = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "docker"
      "input"
      "ydotool"
      "render"
      "video"
    ];
    packages = config.userPackages;
  };

  config = {
    home-manager = {
      extraSpecialArgs = { inherit inputs; };
      useUserPackages = true;
      # move pre-existing files out of the way instead of failing activation
      backupFileExtension = "hm-bak";

      users.${username} = {
        home.username = "shiro";
        home.homeDirectory = "/home/shiro";
        home.stateVersion = "25.11";

        # let Home Manager install and manage itself.
        programs.home-manager.enable = true;

        services.udiskie.enable = true; # auto-mount disks

        home.sessionVariables = {
          XKB_CONFIG_ROOT = "${pkgs.xkeyboard_config}/share/X11/xkb";
        };
      };
    };
  };
}
