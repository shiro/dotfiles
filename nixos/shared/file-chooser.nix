# Use yazi in a floating terminal as the file picker (open/save dialogs) of every
# app that goes through xdg-desktop-portal.
#
# The other parts live in:
# - config/yazi/plugins/filechooser.yazi: picking the folder and file name
# - config/hypr/hyprland.lua: size and position of the window
{ pkgs, config, ... }:
let
  # Tell the wrapper which request it handles, the path contains the D-Bus name of the app:
  # /org/freedesktop/portal/desktop/request/1_234/token
  termfilechooser = pkgs.xdg-desktop-portal-termfilechooser.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/filechooser/filechooser.c --replace-fail \
        'struct xdptf_request *req =' \
        'setenv("FILECHOOSER_HANDLE", handle, 1); struct xdptf_request *req ='
    '';
  });

  # Focus the monitor showing the app that opened the dialog, new windows open on the focused one.
  # Apps with multiple windows: the most recently focused one is used.
  focusMonitor = pkgs.writeShellApplication {
    name = "filechooser-focus-monitor";
    runtimeInputs = [
      pkgs.jq
      pkgs.systemd
      config.programs.hyprland.package
    ];
    text = ''
      sender="''${1#/org/freedesktop/portal/desktop/request/}"
      sender=":''${sender%%/*}"
      pid="$(busctl --user --json=short call org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus GetConnectionUnixProcessID s "''${sender//_/.}" | jq '.data[0]')"
      id="$(hyprctl clients -j | jq --argjson pid "$pid" \
        'map(select(.pid == $pid and .mapped)) | min_by(.focusHistoryID) | .monitor')"
      monitor="$(hyprctl monitors -j | jq -r --argjson id "$id" \
        '.[] | select(.id == $id and (.focused | not)) | .name')"
      if [ -n "$monitor" ]; then
        hyprctl eval "hl.dispatch(hl.dsp.focus({ monitor = \"$monitor\" }))"
      fi
    '';
  };

  # arguments are described in xdg-desktop-portal-termfilechooser(5)
  wrapper = pkgs.writeShellScript "yazi-filechooser" ''
    multiple="$1" directory="$2" save="$3" path="$4" out="$5"

    # the portal escapes single quotes for a shell, but doesn't run us through one
    path="''${path//"'\'''"/"'"}"

    args=()
    export FILECHOOSER_OUT="$out"
    if [ "$save" = 1 ]; then
      export FILECHOOSER_MODE=save
      export FILECHOOSER_NAME="''${path##*/}"
      path="''${path%/*}"
    elif [ "$directory" = 1 ]; then
      export FILECHOOSER_MODE=directory
    else
      export FILECHOOSER_MODE=open
      [ "$multiple" = 1 ] && FILECHOOSER_MODE=open-multiple
      args+=(--chooser-file="$out")
    fi

    # best effort, the dialog has to open either way
    ${focusMonitor}/bin/filechooser-focus-monitor "$FILECHOOSER_HANDLE" > /dev/null || true

    exec ${pkgs.kitty}/bin/kitty --class yazi-filechooser \
      ${pkgs.yazi}/bin/yazi "''${args[@]}" -- "''${path:-/}"
  '';
in
{
  xdg.portal = {
    extraPortals = [ termfilechooser ];
    # replaces the config shipped with Hyprland, so the default has to be repeated
    config.hyprland = {
      default = [
        "hyprland"
        "gtk"
      ];
      "org.freedesktop.impl.portal.FileChooser" = [ "termfilechooser" ];
    };
  };

  environment.etc."xdg/xdg-desktop-portal-termfilechooser/config".text = ''
    [filechooser]
    cmd=${wrapper}
    default_dir=$HOME
    create_help_file=0
    open_mode=suggested
    save_mode=suggested
  '';

  # Firefox only uses the portal inside of flatpak by default (1 = always)
  programs.firefox.preferences."widget.use-xdg-desktop-portal.file-picker" = 1;
}
