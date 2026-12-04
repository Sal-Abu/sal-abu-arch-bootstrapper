# ~/.config/zsh/.zshrc
# Interactive zsh: prompt, completion, history, aliases and plugins.
# Environment variables live in .zprofile.
# Plugins come from Arch packages: zsh-autosuggestions, zsh-syntax-highlighting, fzf.

# Stop here for non-interactive shells (scripts, scp)
[[ $- != *i* ]] && return

stty icrnl       # map Enter (CR) to newline, in case a program left the tty in raw mode
stty stop undef  # free Ctrl+S (normally freezes the terminal)

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------
setopt extended_glob            # ~ # ^ in globs; also needed for the (#q...) check below
setopt globdots                 # globs and completion include dotfiles
setopt no_case_glob no_case_match
setopt interactive_comments     # allow # comments at the prompt
setopt auto_menu menu_complete  # Tab inserts the first match at once
setopt auto_param_slash         # completing a directory adds /
unsetopt prompt_sp              # don't print % for output without a final newline

# ---------------------------------------------------------------------------
# History
# ---------------------------------------------------------------------------
HISTFILE="$XDG_STATE_HOME/zsh/history"
HISTSIZE=10000
SAVEHIST=10000
[[ -d ${HISTFILE:h} ]] || mkdir -p "${HISTFILE:h}"
setopt share_history      # write each command at once and share it across open shells
setopt hist_ignore_dups   # don't store a command that repeats the previous one
setopt hist_ignore_space  # commands starting with a space are not stored

# ---------------------------------------------------------------------------
# Completion
# ---------------------------------------------------------------------------
zmodload zsh/complist
autoload -Uz compinit colors && colors

# Keep the completion cache in ~/.cache, not in the config folder. Rebuild it
# at most once a day: -C skips the slow security check on the other runs.
zcompdump="$XDG_CACHE_HOME/zsh/zcompdump"
[[ -d ${zcompdump:h} ]] || mkdir -p "${zcompdump:h}"
if [[ -n $zcompdump(#qN.mh+24) || ! -f $zcompdump ]]; then
    compinit -d "$zcompdump"
else
    compinit -C -d "$zcompdump"
fi

eval "$(dircolors -b)"  # sets LS_COLORS for ls and the completion menu
zstyle ':completion:*' menu select                                 # Tab opens a navigable menu
zstyle ':completion:*' special-dirs true                           # offer . and ..
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS} ma=0\;33     # colours, yellow highlight
zstyle ':completion:*' file-list true                              # detailed file listing
zstyle ':completion:*' squeeze-slashes false                       # allow /*/ expansion

# ---------------------------------------------------------------------------
# Prompt
# ---------------------------------------------------------------------------
# Segments: hostname, current directory, ❯
NEWLINE=$'\n'
PROMPT="${NEWLINE}%K{#32302f}%F{#d5c4a1} %K{#3c3836}%F{#d5c4a1} %m %K{#504945} %~ %f%k ❯ "

# DATE always holds the current time: it's refreshed before every prompt
# using zsh's built-in strftime, so no external process runs each time.
zmodload zsh/datetime
_refresh_date() { strftime -s DATE '%A, %B %e  %l:%M%P' $EPOCHSECONDS; export DATE }
precmd_functions+=(_refresh_date)
_refresh_date

# Greeting: time and uptime
echo -e "${NEWLINE}\x1b[38;5;137m\x1b[48;5;0m$(print -P '%D{%_I:%M%P}\n') \x1b[38;5;180m\x1b[48;5;0m $(uptime -p | cut -c 4-) \x1b[38;5;223m\x1b[48;5;0m\033[0m"

# ---------------------------------------------------------------------------
# Aliases and functions
# ---------------------------------------------------------------------------
alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias get='paru --bottomup'   # search and install (repo + AUR)
alias remove='paru -Rns'      # uninstall, with unused deps and config
alias clean='paru -Sc'        # clear the package cache
# Download audio as FLAC with metadata (and subtitles where present)
alias mget='yt-dlp -f bestaudio --extract-audio --audio-format flac --embed-subs --add-metadata --embed-metadata --sub-langs "en.*"'

# y: run yazi, then cd into the directory it was in when you quit
function y() {
    local tmp="$(mktemp -t "yazi-cwd.XXXXXX")" cwd
    command yazi "$@" --cwd-file="$tmp"
    IFS= read -r -d '' cwd < "$tmp"
    [ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd"
    command rm -f -- "$tmp"
}

# ---------------------------------------------------------------------------
# Plugins (order matters: syntax highlighting must be last)
# ---------------------------------------------------------------------------
# fzf: Ctrl+R history search, Ctrl+T file picker, Alt+C cd into a directory
source <(fzf --zsh)

source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
