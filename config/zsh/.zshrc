#!/usr/bin/env zsh


[ -d ~/bin ] && export PATH=~/bin:$PATH

# NixOS flake used by `s new-system`/`s update-system`; set it in zshenv to override
# defaults to the host dir whose config declares this machine's hostName
if [ -e /etc/NIXOS ] && [ -z "$NIXOS_SYSTEM_FLAKE" ]; then
  _nixos_host_config=$(grep -lE "hostName = \"$HOST\";" "$DOTFILES"/nixos/*/configuration.nix 2>/dev/null | head -n1)
  [ -n "$_nixos_host_config" ] && export NIXOS_SYSTEM_FLAKE="${_nixos_host_config:h}"
  unset _nixos_host_config
fi



# load zit, the plugin manager
source ${ZDOTDIR}/plugins/zit.zsh
export ZIT_MODULES_PATH="${HOME}/.local/share/zit-modules"

# enable 256 color terminal
[ -z "$TMUX" ] && export TERM=xterm-256color

# let tmux know our cursor color
printf '\e]12;#e7e7f1\007'

# we need advanced globbing for this
configs=(
  ${ZDOTDIR}/*.zsh
  ${ZDOTDIR}/completion/*.zsh
  ${ZDOTDIR}/alias/*
  ${ZDOTDIR}/functions/*.zsh
  ${ZDOTDIR}/key-bindings/*.zsh
  ${ZDOTDIR}/plugins/*
)

# source all .zsh files inside of the zsh/ directory
for config in "${configs[@]}"; do
  source $config;
done

# additional plugins
zit-in "https://github.com/knu/zsh-manydots-magic" "zsh-manydots-magic"
zit-lo "zsh-manydots-magic" "manydots-magic"

zit-in "https://github.com/m45t3r/zit" "zit"

# zit-in "https://github.com/zsh-vi-more/evil-registers" "zsh-vim-register"
zit-in "https://github.com/kutsan/zsh-system-clipboard" "zsh-system-clipboard"
zit-lo "zsh-system-clipboard" "zsh-system-clipboard.zsh"


zit-in "https://github.com/Vifon/zranger" "zranger"
export fpath=($fpath "$ZIT_MODULES_PATH/zranger")
autoload -U zranger


# load local settings
[ -f "$LOCAL_CONFIG_DIR/zsh/zshrc" ] && source "$LOCAL_CONFIG_DIR/zsh/zshrc"
[ -f "$LOCAL_CONFIG_DIR/zsh/alias" ] && source "$LOCAL_CONFIG_DIR/zsh/alias"


# compile everything so it loads faster
[ -z $ZSH_NO_COMPILE ] && zit-lo "zit" "extras/compile-zsh-files.zsh"

if [[ $1 == eval ]]
then
    "$@"
set --
fi

# pnpm
export PNPM_HOME="/home/shiro/.local/share/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME:"*) ;;
  *) export PATH="$PNPM_HOME:$PATH" ;;
esac
# pnpm end


if [ -f "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh" ]; then
  . "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh"
fi
