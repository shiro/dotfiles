# Palm detection by contact size for the touchpad, see palm.bpf.c. Stop the service to turn it off.
{ pkgs, ... }:
let
  touchpad-palm = pkgs.callPackage ./package.nix { };
in
{
  systemd.services.touchpad-palm = {
    description = "Palm detection for the touchpad";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${touchpad-palm}/bin/touchpad-palm ${touchpad-palm}/lib/palm.bpf.o 0018:093A:3014.*";
      # the touchpad may not be there yet
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
