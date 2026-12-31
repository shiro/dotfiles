# kernel and ZFS from the `nixpkgs-xanmod` input, pinned separately from nixpkgs
{ inputs, pkgs, ... }:
{
  nixpkgs.overlays = [
    (
      final: prev:
      let
        pinned = inputs.nixpkgs-xanmod.legacyPackages.${prev.stdenv.hostPlatform.system};
      in
      {
        linuxKernel = prev.linuxKernel // {
          packages = prev.linuxKernel.packages // {
            linux_xanmod_stable = pinned.linuxKernel.packages.linux_xanmod_stable;
          };
        };
        # Also provide the latest version if needed
        linuxPackages_xanmod_latest =
          pinned.linuxPackages_xanmod_latest
            or pinned.linuxKernel.packages.linux_xanmod_latest
              or pinned.linuxPackages_xanmod
                or prev.linuxPackages_latest;
        # Pin ZFS to the same kernel commit to ensure compatibility
        zfs = pinned.zfs;
        zfs_unstable = pinned.zfs_unstable;
      }
    )
  ];

  boot.kernelPackages = pkgs.linuxKernel.packages.linux_xanmod_stable;
}
