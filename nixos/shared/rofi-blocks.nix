{ inputs, ... }:
{
  nixpkgs.overlays = [
    (final: prev: {
      rofi-blocks = inputs.nixpkgs-rofi-blocks.legacyPackages.${prev.stdenv.hostPlatform.system};
    })
  ];
}
