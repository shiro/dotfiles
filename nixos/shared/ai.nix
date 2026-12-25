{ pkgs, ... }:

let
  # Prints the PID of the OpenCode server registered as the shared background
  # service (~/.local/state/opencode/service.json), if that process is still a
  # running `opencode serve`. Nothing if there is none or the entry is stale.
  opencodeServerPid = pkgs.writeShellScript "opencode-server-pid" ''
    reg="''${XDG_STATE_HOME:-$HOME/.local/state}/opencode/service.json"
    pid=$(${pkgs.jq}/bin/jq -r '.pid // empty' "$reg" 2>/dev/null) || exit 0
    [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] || exit 0
    case $(tr '\0' ' ' < "/proc/$pid/cmdline") in
      *opencode*" serve "*) echo "$pid" ;;
    esac
  '';
in
{
  # Keep an OpenCode server running so requests never pay for the cold start
  # or the models.dev fetch.
  #
  # `opencode serve --service` runs once per user: it exits right away (status 0)
  # while another healthy server is registered. A client (TUI, `opencode api`)
  # starts its own detached server when it finds none, e.g. while this unit
  # restarts, and with Restart=always the unit would then loop every few
  # seconds for as long as that server lives. Instead the unit waits for such a
  # server to exit and then takes over. It never stops it, so its sessions keep
  # running; opencode-models-refresh below hands over to the unit.
  systemd.user.services.opencode-serve = {
    enable = true;
    description = "OpenCode server";
    after = [ "network.target" ];
    wantedBy = [ "default.target" ];
    path = with pkgs; [
      git
      bash
      coreutils
      claude-code
      # Local MCP servers (e.g. chrome-devtools-mcp) are launched via npx.
      nodejs
    ];
    serviceConfig = {
      # Provider API keys are read from the user's zsh config at start, so the
      # secret is never copied into the Nix store or a second file. The
      # pre-start step writes only the keys it finds into a runtime file
      # (tmpfs, mode 600). It never fails: a missing zshrc or variable just
      # means that key is not provided.
      RuntimeDirectory = "opencode-serve";
      RuntimeDirectoryMode = "0700";
      #   NVIDIA_API_KEY           NVIDIA provider (opencode.json)
      #   CLAUDE_CODE_OAUTH_TOKEN  long-lived token from `claude setup-token`; the
      #                            Claude Agent provider runs Claude Code, which uses
      #                            it instead of the ~/.claude login
      ExecStartPre = "${pkgs.writeShellScript "opencode-serve-env" ''
        umask 077
        out="$RUNTIME_DIRECTORY/env"
        : > "$out"
        zshrc="$HOME/.local/config/zsh/zshrc"
        [ -r "$zshrc" ] || exit 0
        for name in NVIDIA_API_KEY CLAUDE_CODE_OAUTH_TOKEN; do
          val=""
          while IFS= read -r line || [ -n "$line" ]; do
            case $line in
              "export $name="*) val=''${line#"export $name="} ;;
            esac
          done < "$zshrc"
          val=''${val%\"}; val=''${val#\"}; val=''${val%\'}; val=''${val#\'}
          [ -n "$val" ] && printf '%s=%s\n' "$name" "$val" >> "$out"
        done
        exit 0
      ''}";
      EnvironmentFile = "-%t/opencode-serve/env";
      ExecStart = "${pkgs.writeShellScript "opencode-serve" ''
        pid=$(${opencodeServerPid})
        if [ -n "$pid" ]; then
          echo "OpenCode server $pid (not started by this unit) is running; waiting for it to exit"
          tail --pid="$pid" -f /dev/null
        fi
        exec ${pkgs.opencode}/bin/opencode serve --service
      ''}";
      Restart = "always";
      RestartSec = 3;
    };
  };

  # Claude Code's OAuth access token only lives ~8h and is refreshed lazily by
  # the CLI. The usage readers (waybar claude-usage and the opencode sidebar in
  # config/opencode/vendor/claude-quota) prefer it over the setup-token, which
  # the usage endpoint rate limits; both refresh it themselves when expired, but
  # keeping it fresh here saves them the wait. `claude auth status` refreshes
  # it without spending any usage, so poll it every 4h and after boot.
  # Only needed for a `claude auth login` login: the setup-token in
  # CLAUDE_CODE_OAUTH_TOKEN (see opencode-serve above) doesn't expire this way,
  # so the job skips itself when there is no login file.
  systemd.user.services.claude-token-refresh = {
    description = "Refresh Claude Code OAuth token";
    unitConfig.ConditionPathExists = "%h/.claude/.credentials.json";
    after = [ "network-online.target" ];
    path = [ pkgs.claude-code ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.claude-code}/bin/claude auth status --text";
    };
  };
  systemd.user.timers.claude-token-refresh = {
    description = "Periodically refresh Claude Code OAuth token";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "1min";
      OnCalendar = "0/4:00";
      Persistent = true; # catch up after suspend
    };
  };

  # OPENCODE_DISABLE_MODELS_FETCH (below) means opencode never refreshes its
  # models.dev catalog itself, so the cache goes stale and new models are
  # "not found". Refresh it out-of-band instead: download atomically (never
  # replace the cache with a bad file) and restart the server only when the
  # catalog actually changed, since it keeps the catalog in memory.
  systemd.user.services.opencode-models-refresh = {
    description = "Refresh OpenCode models.dev catalog";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = with pkgs; [
      curl
      coreutils
      diffutils # cmp
      jq
    ];
    serviceConfig = {
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = 30;
      ExecStart = pkgs.writeShellScript "opencode-models-refresh" ''
        set -eu
        dir="''${XDG_CACHE_HOME:-$HOME/.cache}/opencode"
        mkdir -p "$dir"
        tmp="$(mktemp "$dir/models.json.XXXXXX")"
        trap 'rm -f "$tmp"' EXIT
        curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
          --max-time 60 https://models.dev/api.json -o "$tmp"
        # Sanity check: must be a non-trivial JSON object.
        jq -e 'type == "object" and length > 10' "$tmp" > /dev/null
        if ! cmp -s "$tmp" "$dir/models.json"; then
          chmod 644 "$tmp"
          mv "$tmp" "$dir/models.json"
          # Restart whichever server is serving. One a client started is
          # stopped, and opencode-serve, waiting for it, takes over.
          pid=$(${opencodeServerPid})
          main=$(systemctl --user show -p MainPID --value opencode-serve.service)
          if [ -n "$pid" ] && [ "$pid" != "$main" ]; then
            kill "$pid"
          else
            systemctl --user try-restart opencode-serve.service
          fi
        fi
      '';
    };
  };
  systemd.user.timers.opencode-models-refresh = {
    description = "Periodically refresh OpenCode models.dev catalog";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "1min";
      OnCalendar = "hourly";
      Persistent = true; # catch up after suspend
    };
  };

  environment.systemPackages = [ pkgs.opencode ];

  environment.sessionVariables = {
    # The service starts before DNS is up, so the first models.dev fetch hangs
    # for its 10s timeout and blocks the first TUI. Use the local cache, which
    # opencode-models-refresh keeps up to date.
    OPENCODE_DISABLE_MODELS_FETCH = "1";
  };
}
