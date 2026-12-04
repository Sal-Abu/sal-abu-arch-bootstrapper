# ~/.config/zsh/.zprofile
# Login environment: read once by every zsh login shell, including the one
# SDDM uses to start Hyprland, so everything started from the desktop
# inherits these variables.
#
# zsh only looks in ~/.config/zsh because ~/.zshenv sets ZDOTDIR
# (install.sh adds that line). Interactive settings live in .zshrc.

# ---------------------------------------------------------------------------
# Default programs
# ---------------------------------------------------------------------------
export EDITOR="nvim"
export TERMINAL="footclient"   # client of the foot server (foot-server.socket)
export MUSPLAYER="vlc"
export BROWSER="brave"
export MANPAGER='nvim +Man!'   # read man pages in Neovim
export JAVA_OPTIONS='-Xmx8G'   # allow the JVM up to 8 GB of heap

# ---------------------------------------------------------------------------
# XDG base directories, and moving dotfiles out of $HOME
# ---------------------------------------------------------------------------
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache"

export ZDOTDIR="$XDG_CONFIG_HOME/zsh"
export LESSHISTFILE="$XDG_CACHE_HOME/less_history"
export PYTHON_HISTORY="$XDG_DATA_HOME/python/history"

# xdg_or_old VAR NEW OLD: use the tidy XDG folder NEW, unless the program's
# traditional folder OLD already exists and NEW doesn't. That keeps existing
# GPG keys, cargo/rustup and Go tools, npm logins etc. working on a machine
# that had them before these dotfiles.
xdg_or_old() {
    if [[ -e $3 && ! -e $2 ]]; then export "$1=$3"; else export "$1=$2"; fi
}
xdg_or_old GNUPGHOME        "$XDG_DATA_HOME/gnupg"          "$HOME/.gnupg"
xdg_or_old CARGO_HOME       "$XDG_DATA_HOME/cargo"          "$HOME/.cargo"
xdg_or_old GOPATH           "$XDG_DATA_HOME/go"             "$HOME/go"
xdg_or_old GRADLE_USER_HOME "$XDG_DATA_HOME/gradle"         "$HOME/.gradle"
xdg_or_old NUGET_PACKAGES   "$XDG_CACHE_HOME/NuGetPackages" "$HOME/.nuget/packages"
xdg_or_old FFMPEG_DATADIR   "$XDG_CONFIG_HOME/ffmpeg"       "$HOME/.ffmpeg"
export GOBIN="$GOPATH/bin"
[[ $GOPATH == "$XDG_DATA_HOME/go" ]] && export GOMODCACHE="$XDG_CACHE_HOME/go/mod"
# npm reads ~/.npmrc (registry logins) unless told otherwise: only move it
# when there is no ~/.npmrc yet.
[[ -e $HOME/.npmrc ]] || export NPM_CONFIG_USERCONFIG="$XDG_CONFIG_HOME/npm/npmrc"
unfunction xdg_or_old

# ---------------------------------------------------------------------------
# PATH: personal bin, then cargo and go tool installs. typeset -U drops duplicates.
# ---------------------------------------------------------------------------
typeset -U path PATH
path=("$HOME/.local/bin" "$CARGO_HOME/bin" "$GOBIN" $path)
export PATH

# ---------------------------------------------------------------------------
# SSH agent: gcr-ssh-agent (systemd user socket). Keys added with ssh-add, or
# unlocked once, stay available for the whole session. Only used when no other
# agent is set up and the gcr socket is running.
# ---------------------------------------------------------------------------
if [[ -z ${SSH_AUTH_SOCK:-} && -S $XDG_RUNTIME_DIR/gcr/ssh ]]; then
    export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
fi

# ---------------------------------------------------------------------------
# fzf: look of the file picker (Ctrl+T) and history search (Ctrl+R)
# ---------------------------------------------------------------------------
export FZF_DEFAULT_OPTS="--style minimal --color 16 --layout=reverse --height 30% --preview='bat -p --color=always {}'"
export FZF_CTRL_R_OPTS="--style minimal --color 16 --info inline --no-sort --no-preview"

# ---------------------------------------------------------------------------
# less: colours (also used for man pages outside Neovim)
# ---------------------------------------------------------------------------
export LESS="R --use-color -Dd+r -Du+b"
export LESS_TERMCAP_mb=$'\e[1;31m'     # blink    -> bold red
export LESS_TERMCAP_md=$'\e[1;36m'     # bold     -> bold cyan
export LESS_TERMCAP_me=$'\e[0m'
export LESS_TERMCAP_so=$'\e[01;44;33m' # standout -> yellow on blue
export LESS_TERMCAP_se=$'\e[0m'
export LESS_TERMCAP_us=$'\e[1;32m'     # underline -> bold green
export LESS_TERMCAP_ue=$'\e[0m'
