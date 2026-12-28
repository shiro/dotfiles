{
  description = "Nixos config flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-xanmod.url = "github:nixos/nixpkgs/f9a75f41be3a74eab55d3a7679d34ad6cc0da977";
    hyprland.url = "github:hyprwm/Hyprland";
    hyprwhspr.url = "github:goodroot/hyprwhspr";
    catppuccin.url = "github:catppuccin/nix";
    nixpkgs-rofi-blocks.url = "github:edenkras/nixpkgs";
    rose-pine-hyprcursor.url = "github:ndom91/rose-pine-hyprcursor";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    # surge.url = "github:SurgeDM/Surge";
    surge.url = "github:shiro/Surge";
    cached-nix-shell.url = "github:shiro/cached-nix-shell";
    # Firefox with built-in Surfingkeys. Don't make it follow nixpkgs.
    firefox-sk.url = "https://github.com/shiro/firefox/releases/download/v164.0a1-92f071101d/flake.tar.gz";

    figma-linux-next = {
      url = "github:arximus88/figma-linux-next";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  nixConfig = {
    extra-substituters = [
      "https://cache.soopy.moe"
      "https://hyprland.cachix.org"
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "cache.soopy.moe-1:0RZVsQeR+GOh0VQI9rvnHz55nVXkFardDqfm4+afjPo="
      "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-rofi-blocks,
      nixos-hardware,
      nixpkgs-xanmod,
      ...
    }@inputs:
    let
      overlay-rofi-blocks = final: prev: {
        rofi-blocks = nixpkgs-rofi-blocks.legacyPackages.${prev.stdenv.hostPlatform.system};
      };
      # upstream fails some tests, remove when working again
      overlay-openldap = final: prev: {
        openldap = prev.openldap.overrideAttrs {
          doCheck = false;
        };
      };
      # unar pulls in gnustep-base, which fails to compile on current nixpkgs; stub it out until fixed upstream
      overlay-unar-stub = final: prev: {
        unar = prev.runCommand "unar-stub" { } "mkdir -p $out/bin";
      };
      overlay-xanmod = final: prev: {
        linuxKernel = prev.linuxKernel // {
          packages = prev.linuxKernel.packages // {
            linux_xanmod_stable =
              nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.linuxKernel.packages.linux_xanmod_stable;
          };
        };
        # Also provide the latest version if needed
        linuxPackages_xanmod_latest =
          nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.linuxPackages_xanmod_latest
            or nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.linuxKernel.packages.linux_xanmod_latest
              or nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.linuxPackages_xanmod
                or prev.linuxPackages_latest;
        # Pin ZFS to the same kernel commit to ensure compatibility
        zfs = nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.zfs;
        zfs_unstable = nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system}.zfs_unstable;
      };
    in
    {
      nixosConfigurations.default = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          (
            { ... }:
            {
              nixpkgs.overlays = [
                overlay-rofi-blocks
                overlay-openldap
                overlay-unar-stub
                overlay-xanmod
              ];
            }
          )
          ./configuration.nix
          inputs.figma-linux-next.nixosModules.default
          inputs.catppuccin.nixosModules.catppuccin
          inputs.home-manager.nixosModules.default
        ];
      };

    };
}
