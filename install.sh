#!/usr/bin/env bash
# install.sh: set up these dotfiles (Arch + Hyprland + Noctalia) on an Arch
# Linux install. GUIDE.md explains every step.
#
# Usage: bash install.sh [options]
#   (no options)        interactive: choose the user, then an install type
#                       (Laptop/Desktop, Server graphical, Server minimal,
#                       or pick components manually)
#   --dry-run           show every command, change nothing
#   --no-packages       install configs only, no packages
#   --list              list all components and extra apps, then exit
#   --user NAME         install the user files for NAME instead of asking.
#                       NAME may be a new user.
#   -h, --help          show this help
#
# Run as your normal user, not root; sudo is used where needed.
# Existing configs are moved to ~/.dotfiles-backup-<date>/ before copying.

# shellcheck disable=SC2088,SC2016  # "~/..." is display text; single-quoted code runs in inner shells

# POSIX part: re-run under bash when started as "sh install.sh".
if [ -z "${BASH_VERSION:-}" ]; then
    if ! command -v bash >/dev/null 2>&1; then
        printf 'install.sh needs bash (pacman -S bash).\n' >&2; exit 1
    fi
    if [ ! -f "$0" ]; then
        printf 'Run install.sh from a checkout: bash install.sh\n' >&2; exit 2
    fi
    exec bash "$0" "$@"
fi
if ((BASH_VERSINFO[0] < 4)); then echo "install.sh needs bash 4 or newer." >&2; exit 1; fi

set -euo pipefail

# Some environments (su -, containers, systemd-run) leave these unset.
: "${USER:=$(id -un)}" "${HOME:=$(getent passwd "$(id -un)" | cut -d: -f6)}"
export USER HOME

# Scripts repository cloned by the "scripts" component.
readonly SCRIPTS_REPO="https://github.com/Sal-Abu/sal-abu-scripts.git"
# Every file and folder this script creates gets normal permissions
# (755 folders and scripts, 644 files), whatever the caller's umask is.
umask 022

# ============================================================================
# Settings
# ============================================================================
DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DOTFILES"           # where user files are copied from (a staged copy for another user)
STAMP=$(date +%Y%m%d-%H%M%S)
LOG="$HOME/.cache/dotfiles-install.log"   # always in the home of the person running this

# The user the dotfiles are installed for (TARGET_USER) is chosen at the
# start; set_target fills in these paths for them.
TARGET_USER="" TARGET_HOME="" TARGET_GROUP="" OTHER=0
CONFIG="" GNUPGHOME_DIR="" BACKUP_DIR=""

USER_ARG="" DO_PACKAGES=1 DRY_RUN=0 LIST_ONLY=0
GIT_NAME="" GIT_EMAIL=""

usage() { awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$DOTFILES/install.sh"; }

while (($#)); do
    case $1 in
        --list)        LIST_ONLY=1 ;;
        --user)        USER_ARG=${2:?--user needs a value}; shift ;;
        --no-packages) DO_PACKAGES=0 ;;
        --dry-run)     DRY_RUN=1 ;;
        -h|--help)     usage; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
    shift
done

# ============================================================================
# Output and command helpers
# ============================================================================
# Colours only on a terminal (and so not in pipes or redirected output).
if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then
    c_step=$'\e[1;33m' c_ok=$'\e[1;32m' c_warn=$'\e[1;31m' c_dim=$'\e[2m' c_bold=$'\e[1m' c_off=$'\e[0m'
else
    c_step="" c_ok="" c_warn="" c_dim="" c_bold="" c_off=""
fi
step() { printf '\n%s==> %s%s\n' "$c_step" "$*" "$c_off"; }
ok()   { printf '%s  ✓ %s%s\n' "$c_ok" "$*" "$c_off"; }
warn() { printf '%s  ! %s%s\n' "$c_warn" "$*" "$c_off" >&2; }
info() { printf '    %s\n' "$@"; }
die()  { warn "$*"; exit 1; }

# run CMD...: run a command, or only print it with --dry-run
run() {
    if ((DRY_RUN)); then
        printf '%s  [dry-run] %s%s\n' "$c_dim" "$*" "$c_off"
    else
        "$@"
    fi
}

# urun CMD...: run (or with --dry-run print) a command as the target user.
# When that's you, this is plain run. For another user it goes through
# sudo -u, so new files belong to them and their home's permissions apply.
urun() {
    if ((OTHER)); then run sudo -u "$TARGET_USER" -H "$@"; else run "$@"; fi
}

# uexec CMD...: like urun but always executes, for read-only checks.
uexec() {
    if ((OTHER)); then sudo -u "$TARGET_USER" -H "$@"; else "$@"; fi
}

# read_choice PROMPT REGEX: read an answer into ANSWER. Empty or invalid input
# asks again; the script never carries on with an answer you didn't give.
ANSWER=""
read_choice() {
    local reply
    while true; do
        read -r -p "$1" reply || die "Input ended. Stopping."
        reply=${reply#"${reply%%[![:space:]]*}"}
        reply=${reply%"${reply##*[![:space:]]}"}
        if [[ -n $reply && $reply =~ $2 ]]; then ANSWER=$reply; return 0; fi
        if [[ -z $reply ]]; then echo "  Please type an answer." >&2
        else echo "  '$reply' is not one of the options." >&2; fi
    done
}

# ask QUESTION: yes/no question that needs y or n.
ask() {
    read_choice "$1 [y/n] " '^([Yy]([Ee][Ss])?|[Nn][Oo]?)$'
    [[ $ANSWER =~ ^[Yy] ]]
}

# Package lists (packages/*.txt), parsed once by load_lists, in pure bash.
declare -A LIST_CACHE=()
load_lists() {
    local f line words out w
    for f in "$DOTFILES"/packages/*.txt; do
        [[ -f $f ]] || continue
        out=""
        while IFS= read -r line || [[ -n $line ]]; do
            read -ra words <<< "${line%%#*}"
            for w in "${words[@]}"; do out+="$w"$'\n'; done
        done < "$f"
        LIST_CACHE[${f##*/}]=$out
    done
}
# read_list FILE: package names, one per line
read_list() { printf '%s' "${LIST_CACHE[$1]:-}"; }
# first_repo_pkg FILE: first non-AUR package of a list, in REPLY
first_repo_pkg() {
    local p
    REPLY=""
    while IFS= read -r p; do
        [[ -n $p && $p != aur:* ]] && { REPLY=$p; return 0; }
    done <<< "${LIST_CACHE[$1]:-}"
    return 0
}

# install_file SRC DEST [MODE]: copy a file into a root-owned location
install_file() { run sudo install -Dm"${3:-644}" -o root -g root "$1" "$2"; }

# deploy_tree SRC DEST [EXCLUDE...]: copy a folder with fixed modes (755 for
# folders and files starting with #!, 644 otherwise), whatever the source
# modes are. EXCLUDE: folder names to skip (.git and .claude always are).
_deploy_tree() {
    local src=$1 dest=$2; shift 2
    local prune=(-name .git -o -name .claude) x f rel mode head2
    for x in "$@"; do prune+=(-o -name "$x"); done
    umask 022
    while IFS= read -r -d '' f; do
        rel=${f#"$src"/}
        head2=""
        IFS= read -r -n2 head2 < "$f" 2>/dev/null || true
        if [[ $head2 == '#!' ]]; then mode=755; else mode=644; fi
        install -Dm"$mode" "$f" "$dest/$rel"
    done < <(find "$src" -type d \( "${prune[@]}" \) -prune -o -type f -print0)
}
deploy_tree() {
    if ((DRY_RUN)); then
        local count
        count=$(find "$1" -type d \( -name .git -o -name .claude \) -prune -o -type f -print | wc -l)
        run "install $count files from ${1#"$SRC"/} to $2 as $TARGET_USER (scripts 755, others 644)"
        return 0
    fi
    # Runs as the target user, in one process for the whole folder.
    uexec bash -c "$(declare -f _deploy_tree); _deploy_tree \"\$@\"" _deploy_tree "$@"
}

# ============================================================================
# Components
# ============================================================================
# Each component has a package list (packages/<id>.txt, optional), config
# folders copied to ~/.config, systemd units, and an optional setup function
# named setup_<id> (dashes become underscores). They run in the order below.
# Nothing is required: a component only pulls in another (C_REQUIRES) when it
# can't work without it.
#
# C_PROFILES: the install types that include the component.
#   D = Laptop/Desktop, G = Server (graphical), M = Server (minimal)
#   "ask:..." = not included automatically; those types ask a question instead.
COMPONENTS=()
declare -A C_SECTION C_PROFILES C_TITLE C_SHORT C_INFO C_REQUIRES C_CONFIGS C_UNITS C_USER_UNITS C_OFF_NOTE

comp() { COMPONENTS+=("$1"); C_SECTION[$1]=$2; C_PROFILES[$1]=$3; C_TITLE[$1]=$4; C_SHORT[$1]=$5; }

comp base       "Desktop session" "D G M" "Base tools"           "base-devel, git, curl, rsync (needed to build AUR packages)"
C_UNITS[base]="systemd-timesyncd.service fstrim.timer"
C_INFO[base]="Compiler toolchain and git, needed by paru (AUR) and Neovim's tree-sitter parsers. Also enables network time sync and weekly SSD TRIM."

comp hyprland   "Desktop session" "D G"   "Hyprland"             "compositor, portals, audio, network, bluetooth, clipboard"
C_CONFIGS[hyprland]="hypr"
C_UNITS[hyprland]="NetworkManager.service bluetooth.service power-profiles-daemon.service"
C_USER_UNITS[hyprland]="pipewire.socket pipewire-pulse.socket wireplumber.service"
C_INFO[hyprland]="The Hyprland compositor (Lua config in ~/.config/hypr) and everything its binds and the bar rely on: PipeWire audio (volume keys), brightnessctl, playerctl, power profiles (lid binds), NetworkManager, BlueZ, udiskie auto-mount, gnome-keyring, cliphist clipboard history, polkit agent (started by Hyprland itself, so other desktops keep their own) and the XDG portals. Also the Noto fonts. With KWallet in use, gnome-keyring is left out and KWallet stores the passwords."

comp noctalia   "Desktop session" "D G"   "Noctalia"             "shell: bar, launcher, lock screen, notifications, screen recorder"
C_CONFIGS[noctalia]="noctalia fuzzel"
C_OFF_NOTE[noctalia]="Hyprland's bar, launcher (SUPER+E), lock screen and clipboard (F9) come from Noctalia."
C_INFO[noctalia]="Noctalia is the desktop shell: bar, app launcher (SUPER+E), lock screen, notifications, OSD and idle handling. It also generates the colour files for Hyprland, foot and btop from the Noctalia Gold palette. Includes Fira Code, cava (bar visualiser), the fuzzel menu config, and gpu-screen-recorder with the gsr-record script and its bar widget (left click: record menu, right click: quick record / stop)."

comp gpu        "Desktop session" "D G"   "Graphics drivers"     "drivers for the GPU(s) found by the system check"
C_INFO[gpu]="Installs only the drivers for the graphics hardware the system check found: AMD (mesa, vulkan-radeon), Intel (mesa, vulkan-intel, intel-media-driver), NVIDIA Turing or newer (nvidia-open, or nvidia-open-dkms for non-stock kernels, plus nvidia-utils, egl-wayland, libva-nvidia-driver and Hyprland's NVIDIA settings; with NVIDIA as the only GPU the kms hook is taken out of mkinitcpio so nouveau can't load first). 32-bit versions come with Steam. An NVIDIA driver that is already installed is left alone. Older NVIDIA cards use the open nouveau driver (nvidia-580xx-dkms from the AUR is left to you). In a virtual machine: mesa only."

comp foot       "Desktop session" "D G M" "foot"                 "terminal, with the Fira Code Nerd Font"
C_CONFIGS[foot]="foot"
C_USER_UNITS[foot]="foot-server.socket"
C_INFO[foot]="The foot terminal. foot-server.socket starts a foot server on first use, so footclient windows open instantly. On a server it also provides foot's terminfo, so SSH sessions from foot display correctly."

comp tmux       "Terminal" "D G M"        "tmux"                 "terminal multiplexer with the Noctalia-matched status bar"
C_CONFIGS[tmux]="tmux"
C_INFO[tmux]="tmux with ~/.config/tmux/tmux.conf: Ctrl+a prefix, ALT splits, Ctrl+h/j/k/l between tmux panes and Neovim splits, Wayland clipboard."

comp scripts    "Terminal" "ask:D G M"    "Scripts repository"   "clone your scripts repository into a folder you choose"
C_OFF_NOTE[scripts]="The SUPER+key script binds in hypr/config/binds/launchers.lua run scripts from the scripts repository."
C_INFO[scripts]="Clones the scripts repository (SCRIPTS_REPO at the top of install.sh) into a folder you choose, ~/Documents/Code/Scripts by default. The Hyprland binds are pointed at <folder>/keybound. An existing folder is moved to the backup first; an existing clone of the same repository is updated instead. If the clone fails, the install carries on without it."

comp zsh        "Terminal" "D G M"        "zsh"                  "login shell, config in ~/.config/zsh, fzf history search"
C_CONFIGS[zsh]="zsh"
C_OFF_NOTE[zsh]="The session environment (EDITOR, BROWSER, SSH_AUTH_SOCK, XDG paths) lives in zsh/.zprofile and will not be set."
C_INFO[zsh]="zsh with autosuggestions and syntax highlighting, fzf (Ctrl+R/Ctrl+T) and bat previews. Sets ZDOTDIR in your ~/.zshenv (other users are not affected) and, if you agree, makes zsh your login shell. .zprofile also sets the desktop environment variables (EDITOR, BROWSER, SSH agent socket, XDG folders) that the login manager's login shell passes to Hyprland."

comp cli        "Terminal" "D G M"        "CLI tools + git"      "ripgrep, fd, delta, btop, yt-dlp, trash-cli, man pages, git config"
C_CONFIGS[cli]="btop git"
C_INFO[cli]="Everyday command-line tools, the btop config and the git config (delta as pager). Asks whether to set a git name and email (kept in ~/.config/git/user), and whether to keep an existing ~/.gitconfig (its settings override the new config) or move it to the backup."

comp nvim-ide   "Terminal" "D G M"        "Neovim"               "Neovim with plugins, LSP servers, tree-sitter, linters"
C_CONFIGS[nvim-ide]="nvim"
C_REQUIRES[nvim-ide]="base"
C_INFO[nvim-ide]="Neovim and its full config (lazy.nvim, telescope, LSP, tree-sitter, nvim-lint). Downloads spell files, restores plugins pinned in lazy-lock.json, compiles tree-sitter parsers (needs the base tools). The language servers lua_ls, pyright and bashls come from pacman."

comp yazi       "Terminal" "D G M"        "yazi"                 "terminal file manager with previews (SUPER+F)"
C_CONFIGS[yazi]="yazi"
C_OFF_NOTE[yazi]="SUPER+F (filemanager.sh) and the 'y' zsh function need yazi."
C_INFO[yazi]="yazi file manager, used by SUPER+F (filemanager.sh), the 'y' shell function and Neovim (Ctrl+f). Includes previewers (video, PDF, images, archives) and the yafg plugin."

# Login managers: greetd and sddm exclude each other (see DM_IDS).
comp greetd     "Login" "ask:D G"         "greetd + Noctalia greeter" "graphical login matching the Noctalia shell"
C_UNITS[greetd]="greetd.service"
C_INFO[greetd]="greetd with noctalia-greeter (both in [extra]). Writes /etc/greetd/config.toml (backup kept) and runs the greeter's own system setup (PAM session line, /var/lib/noctalia-greeter, appearance). Replaces another login manager only if you agree. With autologin on a LUKS root unlocked by the sd-encrypt hook, pam_fde_boot_pw (AUR) unlocks gnome-keyring with the disk password."

comp sddm       "Login" "ask:D G"         "SDDM login screen"    "graphical login with the Breeze theme, Hyprland pre-selected"
C_UNITS[sddm]="sddm.service"
C_INFO[sddm]="SDDM with Plasma's Breeze greeter theme (pulls in plasma-desktop for the theme files), Num Lock on, last user and session remembered, Hyprland pre-selected on first boot. Replaces another login manager only if you agree."

comp autologin  "Login" "ask:D G M"       "Autologin"            "log in at boot without a password (greetd, SDDM, or tty1)"
C_INFO[autologin]="greetd: adds an [initial_session] to /etc/greetd/config.toml. SDDM: writes /etc/sddm.conf.d/20-autologin.conf. No login manager: autologin on the tty1 console (getty@tty1 drop-in). You choose the user and session. Anyone who can power on the machine gets your session, so this suits machines with full-disk encryption. greetd starts the session through your login shell, so .zprofile applies. The keyring stays locked until apps ask for its password, except with greetd on a LUKS root (sd-encrypt hook), where pam_fde_boot_pw unlocks it with the disk password."

comp fingerprint Fingerprint "ask:D G M"  "Fingerprint reader"   "fingerprint reader support (fprintd); you enroll fingers afterwards"
C_INFO[fingerprint]="Installs fprintd. Enroll fingers afterwards: fprintd-enroll -f right-index-finger, then fprintd-verify. On its own this changes no login settings: pick fp-sudo, fp-greetd or fp-sddm for that."

comp fp-sudo    Fingerprint "ask:D G M"   "Fingerprint for sudo" "sudo accepts a fingerprint; the password still works"
C_REQUIRES[fp-sudo]="fingerprint"
C_INFO[fp-sudo]="Adds 'auth sufficient pam_fprintd.so' to the top of /etc/pam.d/sudo (a backup is kept as sudo.dotfiles.bak). sudo then asks for your finger first; if that fails or times out it falls back to the password. Until you enroll a finger, sudo simply asks for the password as before."

comp fp-greetd  Fingerprint "ask:D G"     "Fingerprint at greetd" "greetd: type your password, or press Enter and scan"
C_REQUIRES[fp-greetd]="fingerprint greetd"
C_INFO[fp-greetd]="Adds a password-first fingerprint rule to /etc/pam.d/greetd, before its system-local-login include (backup kept as greetd.dotfiles.bak). Type your password, or leave it empty, press Enter and scan. Until you enroll a finger, nothing changes. A fingerprint login leaves the keyring locked."

comp fp-sddm    Fingerprint "ask:D G"     "Fingerprint at SDDM"  "SDDM: type your password, or press Enter and scan"
C_REQUIRES[fp-sddm]="fingerprint sddm"
C_INFO[fp-sddm]="Adds a password-first fingerprint rule to /etc/pam.d/sddm (Arch wiki method; backup kept as sddm.dotfiles.bak). Type your password, or leave it empty, press Enter and scan. Until you enroll a finger, nothing changes. A fingerprint login leaves the keyring locked."

comp kde        "Desktop apps" "D G"      "Dolphin + Qt/KDE look" "GUI file manager (SUPER+SHIFT+F), Qt theming, Open-with menus"
C_OFF_NOTE[kde]="SUPER+SHIFT+F and SUPER+SHIFT+Z open Dolphin."
C_INFO[kde]="Dolphin with thumbnails, archives and network folders, plus the KDE/Qt integration that makes Qt apps follow the theme outside Plasma (plasma-integration, Breeze, qt6ct, Kvantum) and nwg-look for GTK settings. Also builds the KDE service cache so 'Open with' works."

comp capture    "Desktop apps" "D G"      "Screen OCR"           "SUPER+C: select a region, copy its text"
C_OFF_NOTE[capture]="SUPER+C (screen-text OCR) needs grim, slurp and tesseract."
C_INFO[capture]="grim + slurp + tesseract for SUPER+C, which turns any region of the screen into text on the clipboard. Region screenshots (Print) and recording come with Noctalia."

comp media      "Desktop apps" "D"        "Media apps"           "VLC, Strawberry, zathura + wofi (SUPER+R book picker)"
C_CONFIGS[media]="vlc strawberry"
C_OFF_NOTE[media]="SUPER+R (book picker) needs wofi and zathura."
C_INFO[media]="VLC for video, Strawberry for music (with GStreamer codecs), zathura for PDF/EPUB and wofi for the SUPER+R reading-list picker. Installs their configs."

comp brave      "Desktop apps" "D"        "Brave browser (AUR)"  "default browser, SUPER+B"
C_REQUIRES[brave]="base"
C_OFF_NOTE[brave]="SUPER+B and \$BROWSER point at brave (change M.browser in hypr/config/variables.lua)."
C_INFO[brave]="brave-bin from the AUR (paru is built first if needed, which needs the base tools). It is the default browser in variables.lua and .zprofile."

comp printing   System "D"                "Printing and scanning" "CUPS, network printer discovery, SANE"
C_UNITS[printing]="cups.socket avahi-daemon.service"
C_INFO[printing]="CUPS with common drivers and a Print-to-PDF printer, Avahi + nss-mdns to find network printers (asks before editing /etc/nsswitch.conf), SANE with driverless network scanners and Skanlite."

comp firewall   System "D G M"            "Firewall (ufw)"       "deny incoming, allow outgoing"
C_UNITS[firewall]="ufw.service"
C_INFO[firewall]="ufw with default deny for incoming and allow for outgoing connections, started at boot. Before installing you see what currently accepts connections from the network and choose what to allow (all, some, none, or ports you type). SSH stays reachable when sshd runs or you are connected over SSH, and mDNS is allowed for printer discovery. Not enabled if another firewall (firewalld, nftables, iptables) is active."

comp maintenance System "D G M"           "Maintenance timers"   "package cache cleanup, mirror refresh, disk health"
C_UNITS[maintenance]="paccache.timer reflector.timer"
C_INFO[maintenance]="Weekly paccache (keep 3 versions) and smartctl for disk health. reflector (weekly mirror refresh for the countries you name) only if you agree; an existing reflector setup is kept."

comp firmware   System "ask:D G M"        "Firmware updates (fwupd)" "UEFI, SSD, dock firmware from LVFS (not in VMs)"
C_UNITS[firmware]="fwupd-refresh.timer"
C_INFO[firmware]="fwupd and its daily metadata refresh timer. Updates are never applied on their own: check with fwupdmgr get-updates, apply with fwupdmgr update. Not offered inside a virtual machine."

comp hardware   System "D G M"            "Hardware support"     "CPU microcode, laptop audio firmware, zram swap, NTFS/exFAT"
C_INFO[hardware]="amd-ucode or intel-ucode (detected; GRUB's menu is regenerated only when mkinitcpio lacks the microcode hook, and only when that is safe), sof-firmware for laptop audio, alsa-utils, compressed swap in RAM (zram, unless zram is already set up) and tools to mount NTFS, exFAT and FAT drives."

comp ssh-gpg    System "D G M"            "SSH and GPG"          "ssh client with keyring agent, GnuPG with Qt pinentry"
C_USER_UNITS[ssh-gpg]="gcr-ssh-agent.socket"
C_INFO[ssh-gpg]="OpenSSH with gnome-keyring's gcr-ssh-agent (keys unlocked once per session), a ~/.ssh/config template (only if you have none) and GnuPG in ~/.local/share/gnupg with pinentry-qt (pinentry-curses in the terminal when Hyprland isn't selected). The SSH server (sshd) is installed; the server install types enable it and let it through the firewall, otherwise you are asked. An SSH agent you already use is kept unless you choose to switch. Keys in an existing ~/.gnupg stay where they are."

comp vm-guest   System "D G M"            "VM guest tools"       "guest agent for the virtual machine (only offered inside a VM)"
C_INFO[vm-guest]="Only useful inside a virtual machine (the install types add it automatically there): qemu-guest-agent and spice-vdagent for KVM/QEMU, VirtualBox guest utilities, open-vm-tools for VMware, hyperv for Hyper-V."

comp apps       Applications "ask:D G M"  "Extra apps"           "applications you pick from a list (presets per install type)"
C_REQUIRES[apps]="base"
C_INFO[apps]="Extra applications, picked from a list after the selection: a preset (Desktop, Graphical Server, Minimal Server) or your own choice. Steam enables the [multilib] repository (backup kept). AUR apps are built with the base tools. Tailscale is installed but not enabled (sudo systemctl enable --now tailscaled). Claude Code: Anthropic's installer is downloaded and run as you, if you agree."

declare -A SEL=()
selected() { [[ -n ${SEL[$1]:-} ]]; }
known()    { [[ -n ${C_TITLE[$1]:-} ]]; }
MSGS=()    # notes shown after a change

flush_msgs() {
    local m
    for m in "${MSGS[@]}"; do printf '%s  %s%s\n' "$c_warn" "$m" "$c_off"; done
    MSGS=()
}

DM_IDS="greetd sddm"   # login managers: at most one is selected

# chosen_dm: the selected login manager component, empty if none
chosen_dm() {
    local d
    for d in $DM_IDS; do selected "$d" && { echo "$d"; return 0; }; done
    return 0
}

# enable_comp ID: select a component and everything it requires
enable_comp() {
    local r d
    if [[ " $DM_IDS " == *" $1 "* ]]; then
        for d in $DM_IDS; do
            if [[ $d != "$1" ]] && selected "$d"; then
                MSGS+=("Deselected '${C_TITLE[$d]}' (only one login manager).")
                disable_comp "$d"
            fi
        done
    fi
    SEL[$1]=1
    for r in ${C_REQUIRES[$1]:-}; do
        if ! selected "$r"; then
            MSGS+=("Also selected '${C_TITLE[$r]}' (needed by '${C_TITLE[$1]}').")
            enable_comp "$r"
        fi
    done
}

# disable_comp ID: deselect a component and everything that requires it
disable_comp() {
    local id
    unset "SEL[$1]"
    for id in "${COMPONENTS[@]}"; do
        if selected "$id" && [[ " ${C_REQUIRES[$id]:-} " == *" $1 "* ]]; then
            MSGS+=("Also deselected '${C_TITLE[$id]}' (it needs '${C_TITLE[$1]}').")
            disable_comp "$id"
        fi
    done
}

list_components() {
    local id section="" where
    echo "Install types: D = Laptop/Desktop, G = Server (graphical), M = Server (minimal)."
    echo "'ask' = those types ask a question instead of installing it automatically."
    for id in "${COMPONENTS[@]}"; do
        if [[ ${C_SECTION[$id]} != "$section" ]]; then
            section=${C_SECTION[$id]}
            printf '\n%s%s%s\n' "$c_bold" "$section" "$c_off"
        fi
        where=${C_PROFILES[$id]}
        [[ $where == ask:* ]] && where="ask ${where#ask:}"
        printf '  %-12s %-9s %s\n' "$id" "$where" "${C_SHORT[$id]}"
    done
    echo
    echo "Extra apps (picked from a list during the install; presets: D = Desktop, G = Graphical server, M = Minimal server):"
    local a
    for a in "${!APP_NAME[@]}"; do
        printf '  %-12s %-4s %s\n' "${APP_NAME[a]}" "${APP_PRESET[a]}" "${APP_DESC[a]}"
    done
    echo
    echo "Scripts: the install asks whether to clone $SCRIPTS_REPO, and into which folder."
    echo
}

show_info() {
    local id=$1 pkgs
    pkgs=$(read_list "$id.txt" | sed 's/^aur://' | tr '\n' ' ')
    printf '\n%s%s%s  (%s)\n' "$c_bold" "${C_TITLE[$id]}" "$c_off" "$id"
    fold -s -w 76 <<< "${C_INFO[$id]}" | sed 's/^/  /'
    [[ -n $pkgs ]] && fold -s -w 74 <<< "Packages: $pkgs" | sed 's/^/  /'
    [[ -n ${C_CONFIGS[$id]:-} ]] && echo "  Configs:  ~/.config/{${C_CONFIGS[$id]// /,}}"
    [[ -n ${C_REQUIRES[$id]:-} ]] && echo "  Needs:    ${C_REQUIRES[$id]}"
    read -r -p "  (press Enter to go back) " _ || true
}

# --- Checklist menu (components, apps, firewall ports) ----------------------
# The caller sets CL_ITEMS (ids) and these callbacks:
#   CL_LABEL id   sets L_SECTION, L_TITLE, L_SHORT
#   CL_ON id      true if the item is selected
#   CL_SET id 0|1 deselect / select
#   CL_INFO id    detail screen (optional, empty = none)
CL_ITEMS=() CL_LABEL="" CL_ON="" CL_SET="" CL_INFO=""

run_checklist() {
    local heading=$1 input tok n id section mark count
    while true; do
        printf '\n%s%s%s\n' "$c_bold" "$heading" "$c_off"
        section="" n=0
        for id in "${CL_ITEMS[@]}"; do
            n=$((n + 1))
            "$CL_LABEL" "$id"
            if [[ -n $L_SECTION && $L_SECTION != "$section" ]]; then
                section=$L_SECTION
                printf '%s%s%s\n' "$c_bold" "$section" "$c_off"
            fi
            if "$CL_ON" "$id"; then mark="${c_ok}[x]${c_off}"; else mark="[ ]"; fi
            printf '  %2d %s %-26s %s%s%s\n' "$n" "$mark" "$L_TITLE" "$c_dim" "$L_SHORT" "$c_off"
        done
        flush_msgs
        echo
        echo "Type numbers to toggle (e.g. '2 5 9')$([[ -n $CL_INFO ]] && echo ", ?N for details on item N"),"
        echo "a = all, n = none, c = continue, q = quit."
        read -r -p "> " input || die "Input ended. Stopping."
        input=${input//[[:space:]]/ }
        case ${input// /} in
            "")  MSGS+=("Please type item numbers, or c to continue.") ;;
            q)   exit 0 ;;
            a)   for id in "${CL_ITEMS[@]}"; do "$CL_SET" "$id" 1; done ;;
            n)   for id in "${CL_ITEMS[@]}"; do "$CL_SET" "$id" 0; done ;;
            c)
                count=0
                for id in "${CL_ITEMS[@]}"; do "$CL_ON" "$id" && count=$((count + 1)); done
                if ((count)); then break; fi
                MSGS+=("Nothing is selected. Select at least one item, or q to quit.") ;;
            \?*)
                n=${input#*\?}; n=${n// /}
                if [[ -n $CL_INFO && $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#CL_ITEMS[@]})); then
                    "$CL_INFO" "${CL_ITEMS[n-1]}"
                else
                    MSGS+=("No item '$n'.")
                fi ;;
            *)
                for tok in $input; do
                    if [[ $tok =~ ^[0-9]+$ ]] && ((tok >= 1 && tok <= ${#CL_ITEMS[@]})); then
                        id=${CL_ITEMS[tok-1]}
                        if "$CL_ON" "$id"; then "$CL_SET" "$id" 0; else "$CL_SET" "$id" 1; fi
                    else
                        MSGS+=("Ignored '$tok': not an item number.")
                    fi
                done ;;
        esac
    done
}

comp_label() {
    L_SECTION=${C_SECTION[$1]} L_TITLE=${C_TITLE[$1]} L_SHORT=${C_SHORT[$1]}
    [[ -n ${INSTALLED_COMP[$1]:-} ]] && L_TITLE+=" (installed)"
    return 0
}
comp_set()   { if (($2)); then enable_comp "$1"; else disable_comp "$1"; fi; }

choose_components() {
    CL_ITEMS=("${COMPONENTS[@]}") CL_LABEL=comp_label CL_ON=selected CL_SET=comp_set CL_INFO=show_info
    run_checklist "Components"
}

# --- Install types ------------------------------------------------------------
PROFILE=""   # desktop | server-gui | server-min | manual

# Display manager currently enabled (sddm, gdm, lightdm, ...), empty if none.
current_dm() {
    local link
    link=$(readlink /etc/systemd/system/display-manager.service 2>/dev/null) || return 0
    basename "$link" .service
}

apply_profile() {
    local letter id
    case $1 in
        desktop)    letter=D ;;
        server-gui) letter=G ;;
        server-min) letter=M ;;
        *) die "Unknown install type '$1' (desktop, server-gui, server-min)." ;;
    esac
    SEL=()
    for id in "${COMPONENTS[@]}"; do
        [[ ${C_PROFILES[$id]} != ask:* && " ${C_PROFILES[$id]} " == *" $letter "* ]] || continue
        [[ $id == vm-guest && -z $VIRT ]] && continue
        enable_comp "$id"
    done
    MSGS=()
}

# ask_login_manager: which login manager an install type sets up.
ask_login_manager() {
    printf '\n%sLogin screen%s (in use now: %s)\n' "$c_bold" "$c_off" "${EXISTING_DM:-none}"
    echo "  1) greetd + Noctalia greeter"
    echo "  2) SDDM (Breeze theme)"
    echo "  3) None / keep what is there"
    read_choice "Login screen [1-3]: " '^[1-3]$'
    case $ANSWER in
        1) enable_comp greetd ;;
        2) enable_comp sddm ;;
    esac
    MSGS=()
}

# The items a type doesn't install on its own: one question each.
profile_questions() {
    [[ $PROFILE == server-min ]] || ask_login_manager
    echo
    case $(autologin_mode) in
        skip)
            if [[ -n $(autologin_existing) ]]; then
                info "Autologin isn't asked: it is already set up ($(autologin_existing))."
            else
                info "Autologin isn't asked: login manager '$EXISTING_DM' is in charge (set it up in its own settings)."
            fi ;;
        *)
            ((ROOT_ENCRYPTED)) || warn "Your root partition is not encrypted: with autologin, anyone who switches the machine on gets your session."
            if ask "Log in automatically at boot, without a password ($(autologin_label) autologin)?"; then
                enable_comp autologin
            fi ;;
    esac
    local fp=0
    if [[ -n $VIRT ]]; then
        info "Fingerprint questions skipped: this is a virtual machine."
    elif ((FPRINTD_INSTALLED)); then
        info "Fingerprint reader support (fprintd) is already installed."
        fp=1
    elif ask "Install fingerprint reader support (fprintd)? You enroll fingers yourself afterwards."; then
        enable_comp fingerprint
        fp=1
    fi
    if ((fp)); then
        if ((PAM_SUDO_FP)); then
            info "sudo already accepts a fingerprint."
        elif ask "  Let sudo accept a fingerprint (once you have enrolled one)?"; then
            enable_comp fp-sudo
        fi
        local dm
        dm=$(chosen_dm)
        if [[ -n $dm ]]; then
            if { [[ $dm == sddm ]] && ((PAM_SDDM_FP)); } || { [[ $dm == greetd ]] && ((PAM_GREETD_FP)); }; then
                info "The ${C_TITLE[$dm]} login already accepts a fingerprint."
            elif ask "  Let the ${C_TITLE[$dm]} login accept a fingerprint (once enrolled)?"; then
                enable_comp "fp-$dm"
            fi
        fi
    fi
    if [[ -n $VIRT ]]; then
        info "fwupd skipped: this is a virtual machine."
    elif pkg_installed fwupd; then
        info "fwupd is already installed."
        enable_comp firmware
    elif ask "Install fwupd for firmware updates (UEFI, SSDs, docks; you apply them yourself)?"; then
        enable_comp firmware
    fi
    if ask "Clone your scripts repository ($SCRIPTS_REPO)? You choose the folder next."; then
        enable_comp scripts
    fi
    if ask "Install extra apps? (you pick them from a list next)"; then
        enable_comp apps
    fi
    MSGS=()
}


choose_install_type() {
    printf '\n%sWhat do you want to install?%s\n' "$c_bold" "$c_off"
    echo "  1) Laptop/Desktop             all of the dotfiles"
    echo "  2) Server (graphical)         Hyprland desktop + terminal, no extra apps or scripts"
    echo "  3) Server (minimal)           terminal only: foot, zsh, tmux, Neovim, yazi, CLI tools"
    echo "  4) Choose manually            pick every component yourself"
    echo "  Servers also get the SSH server, firewall, maintenance timers and hardware support."
    read_choice "Install type [1-4]: " '^[1-4]$'
    case $ANSWER in
        1) PROFILE=desktop ;;
        2) PROFILE=server-gui ;;
        3) PROFILE=server-min ;;
        4) PROFILE=manual ;;
    esac
    if [[ $PROFILE == manual ]]; then
        SEL=()
        choose_components
    else
        apply_profile "$PROFILE"
        flush_msgs
        profile_questions
    fi
}

# --- Scripts repository ---------------------------------------------------------
SCRIPTS_DIR_ANS=""   # absolute folder to clone into; empty = not asked yet
SCRIPTS_STATUS=""    # outcome of the clone step, shown in the summary

# scripts_dir_resolve PATH: absolute path inside the target home, in REPLY.
# Fails for paths outside it, the home folder itself, its main folders, and
# characters other than letters, digits and . _ - + @ / (the path goes into
# a sed command and a Lua string).
scripts_dir_resolve() {
    local p=$1 x
    case $p in
        "~") p=$TARGET_HOME ;;
        "~/"*) p=$TARGET_HOME/${p#"~/"} ;;
        /*) ;;
        *) p=$TARGET_HOME/$p ;;
    esac
    while [[ $p == */ ]]; do p=${p%/}; done
    REPLY=$p
    [[ $p =~ ^/[A-Za-z0-9._/+@-]+$ ]] || return 1
    [[ /$p/ != */../* && /$p/ != */./* && $p != *//* ]] || return 1
    [[ $p == "$TARGET_HOME"/?* ]] || return 1
    for x in .config .local .local/share .local/state .local/bin .cache .ssh .gnupg \
             Documents Desktop Downloads Music Pictures Videos; do
        [[ $p != "$TARGET_HOME/$x" ]] || return 1
    done
    [[ $p != "$GNUPGHOME_DIR" && $p != "$CONFIG" ]]
}

# scripts_origin DIR: remote URL of the git clone in DIR (empty if none)
scripts_origin() { uexec git -C "$1" config --get remote.origin.url 2>/dev/null || true; }

# scripts_dir_foreign DIR: DIR exists, is not empty and is not a clone of SCRIPTS_REPO
scripts_dir_foreign() {
    uexec test -e "$1" 2>/dev/null || return 1
    [[ $(scripts_origin "$1") != "$SCRIPTS_REPO" ]] || return 1
    uexec find "$1" -maxdepth 0 -empty 2>/dev/null | grep -q . && return 1
    return 0
}

ask_scripts() {
    selected scripts || return 0
    [[ -n $SCRIPTS_DIR_ANS ]] && return 0
    local def="$TARGET_HOME/Documents/Code/Scripts" input tilde='~'
    echo "Scripts repository: $SCRIPTS_REPO"
    while true; do
        read -r -p "  Clone it into which folder? [${def/#$TARGET_HOME/$tilde}] " input || die "Input ended. Stopping."
        scripts_dir_resolve "${input:-$def}" && break
        echo "  Use a new or scripts-only folder inside $TARGET_HOME (letters, digits, . _ - + @ /)." >&2
    done
    SCRIPTS_DIR_ANS=$REPLY
    if scripts_dir_foreign "$SCRIPTS_DIR_ANS" \
       && ! ask "  $SCRIPTS_DIR_ANS already has other files. Move it to the backup and clone there?"; then
        disable_comp scripts
        SCRIPTS_DIR_ANS=""
        MSGS+=("Scripts left out (folder in use). Use s in the summary to pick another folder.")
        flush_msgs
    fi
}

# point_binds: make M.scripts in variables.lua use <clone>/keybound
point_binds() {
    local f=$CONFIG/hypr/config/variables.lua val
    val="\$HOME/${SCRIPTS_DIR_ANS#"$TARGET_HOME"/}/keybound"
    if ((DRY_RUN)); then
        selected hyprland && run "set M.scripts = \"$val\" in $f"
        return 0
    fi
    uexec test -f "$f" 2>/dev/null || return 0
    urun sed -i "s#^M\.scripts = \"[^\"]*\"#M.scripts = \"$val\"#" "$f"
    ok "Hyprland binds use $val"
}

# setup_scripts: clone (or update) the scripts repository. Never fatal: any
# failure is reported and the install moves on.
setup_scripts() {
    step "Scripts repository"
    local dest=$SCRIPTS_DIR_ANS tmp
    local git_safe=(env GIT_TERMINAL_PROMPT=0 git -c credential.helper=)
    if [[ -z $dest ]]; then
        SCRIPTS_STATUS="not cloned: no folder chosen"; warn "Scripts not cloned: no folder chosen."; return 0
    fi
    if ((! DRY_RUN)) && ! command -v git >/dev/null; then
        SCRIPTS_STATUS="not cloned: git is missing"; warn "Scripts not cloned: git is missing (pacman -S git)."; return 0
    fi
    if [[ $(scripts_origin "$dest") == "$SCRIPTS_REPO" ]]; then
        if urun "${git_safe[@]}" -C "$dest" pull --ff-only --quiet; then
            SCRIPTS_STATUS="updated in $dest"; ok "Scripts updated in $dest"
        else
            SCRIPTS_STATUS="not updated (git pull failed), existing clone kept"
            warn "Scripts not updated: git pull failed. The existing clone in $dest is kept."
        fi
        point_binds
        return 0
    fi
    if ((DRY_RUN)); then
        run "git clone --depth 1 $SCRIPTS_REPO $dest (through a temporary folder)"
        SCRIPTS_STATUS="would be cloned to $dest"
        point_binds
        return 0
    fi
    if ! urun mkdir -p "${dest%/*}" || ! tmp=$(uexec mktemp -d "${dest%/*}/.scripts-clone.XXXXXX"); then
        SCRIPTS_STATUS="not cloned: can't write to ${dest%/*}"; warn "Scripts not cloned: can't write to ${dest%/*}."; return 0
    fi
    if ! urun timeout 300 "${git_safe[@]}" clone --depth 1 --quiet -- "$SCRIPTS_REPO" "$tmp/repo"; then
        urun rm -rf "$tmp" || true
        SCRIPTS_STATUS="not cloned: git clone failed"
        warn "Scripts not cloned: git clone failed (wrong URL, no network, or a private repository). Continuing."
        return 0
    fi
    if uexec test -e "$dest"; then
        uexec rmdir "$dest" 2>/dev/null || backup_path "$dest"
    fi
    urun mv "$tmp/repo" "$dest"
    urun rm -rf "$tmp"
    SCRIPTS_STATUS="cloned to $dest"
    ok "Scripts cloned to $dest"
    point_binds
}

# --- Extra apps --------------------------------------------------------------------
# One line per app:  name | presets (D = Desktop, G = Graphical server,
#                    M = Minimal server) | packages (aur: = from the AUR) | description
APP_DEFS=(
    "steam|D|steam|Steam (enables the multilib repository)"
    "lutris|D|lutris|Lutris game launcher"
    "wine|D|wine winetricks|Wine + winetricks"
    "obs|D|obs-studio|OBS Studio (recording, streaming)"
    "gimp|D|gimp|GIMP image editor"
    "kdenlive|D|kdenlive|Kdenlive video editor"
    "godot|D|godot|Godot game engine"
    "discord|D|discord|Discord"
    "signal|D|signal-desktop|Signal"
    "qbittorrent|D|qbittorrent|qBittorrent"
    "floorp|D|aur:floorp-bin|Floorp browser (AUR)"
    "onlyoffice|D|aur:onlyoffice-bin|OnlyOffice (AUR)"
    "firefox|DG|firefox|Firefox"
    "tailscale|DGM|tailscale|Tailscale VPN (installed, not enabled)"
    "claude|DGM|bubblewrap socat|Claude Code (Anthropic's installer) + sandbox tools"
)
# Parsed once into parallel arrays (no subshell per lookup).
APP_NAME=() APP_PRESET=() APP_PKGS=() APP_DESC=()
declare -A APP_IDX=()
for _i in "${!APP_DEFS[@]}"; do
    IFS='|' read -r _n _p _k _d <<< "${APP_DEFS[_i]}"
    APP_NAME[_i]=$_n APP_PRESET[_i]=$_p APP_PKGS[_i]=$_k APP_DESC[_i]=$_d
    APP_IDX[$_n]=$_i
done
unset _i _n _p _k _d
declare -A APP_SEL=()
APPS_CHOSEN=0

app_on()  { [[ -n ${APP_SEL[$1]:-} ]]; }
app_set() { if (($2)); then APP_SEL[$1]=1; else unset "APP_SEL[$1]"; fi; }
app_chosen() { local i=${APP_IDX[$1]:-}; [[ -n $i ]] && app_on "$i"; }
app_installed() {
    local pk
    if [[ ${APP_NAME[$1]} == claude ]]; then claude_installed; return; fi
    pk=${APP_PKGS[$1]%% *}
    pkg_installed "${pk#aur:}"
}
app_label() {
    L_SECTION="" L_TITLE=${APP_NAME[$1]} L_SHORT=${APP_DESC[$1]}
    app_installed "$1" && L_TITLE+=" (installed)"
    return 0
}

claude_installed() {
    uexec test -x "$TARGET_HOME/.local/bin/claude" 2>/dev/null || { ((! OTHER)) && command -v claude >/dev/null; }
}

# select_apps desktop|server-gui|server-min|none|LIST
select_apps() {
    local i want=$1 letter="" name
    APP_SEL=()
    case $want in
        none) disable_comp apps; APPS_CHOSEN=1; return 0 ;;
        desktop) letter=D ;;
        server-gui) letter=G ;;
        server-min) letter=M ;;
        *)
            for name in ${want//,/ }; do
                i=${APP_IDX[$name]:-}
                [[ -n $i ]] || die "Unknown app '$name' (see --list)."
                APP_SEL[$i]=1
            done
            APPS_CHOSEN=1
            return 0 ;;
    esac
    for i in "${!APP_NAME[@]}"; do
        [[ ${APP_PRESET[i]} == *"$letter"* ]] && APP_SEL[$i]=1
    done
    APPS_CHOSEN=1
}

choose_apps() {
    printf '\n%sWhich extra apps?%s\n' "$c_bold" "$c_off"
    echo "  1) Desktop            games, creative tools, chat, browsers, office, Tailscale, Claude Code"
    echo "  2) Graphical Server   Firefox, Tailscale, Claude Code"
    echo "  3) Minimal Server     Tailscale, Claude Code"
    echo "  4) None               start with an empty list and pick your own"
    echo "  5) Cancel             no extra apps"
    read_choice "Extra apps [1-5]: " '^[1-5]$'
    case $ANSWER in
        1) select_apps desktop ;;
        2) select_apps server-gui ;;
        3) select_apps server-min ;;
        4) APP_SEL=() ;;
        5) select_apps none; return 0 ;;
    esac
    # Show the list either way, so a preset can be adjusted.
    CL_ITEMS=("${!APP_NAME[@]}")
    CL_LABEL=app_label CL_ON=app_on CL_SET=app_set CL_INFO=""
    run_checklist "Extra apps"
    APPS_CHOSEN=1
}

app_packages() {
    local i p
    for i in "${!APP_SEL[@]}"; do
        # shellcheck disable=SC2086  # space-separated package names
        for p in ${APP_PKGS[i]}; do printf '%s\n' "$p"; done
    done
    return 0
}

# ============================================================================
# Target user
# ============================================================================
set_target() {
    TARGET_USER=$1
    if getent passwd "$1" >/dev/null; then
        TARGET_HOME=$(getent passwd "$1" | cut -d: -f6)
        TARGET_GROUP=$(id -gn "$1")
    else   # only in a dry run, for a user that would be created
        TARGET_HOME="/home/$1" TARGET_GROUP=$1
    fi
    if [[ $1 == "$USER" ]]; then
        OTHER=0
    else
        OTHER=1
    fi
    # Always ~/.config: .zshenv and .zprofile point there, whatever
    # XDG_CONFIG_HOME is set to in the shell that runs this.
    CONFIG="$TARGET_HOME/.config"
    GNUPGHOME_DIR="$TARGET_HOME/.local/share/gnupg"     # matches GNUPGHOME in .zprofile
    BACKUP_DIR="$TARGET_HOME/.dotfiles-backup-$STAMP"
}

# ensure_user NAME: NAME exists, or offer to create it
ensure_user() {
    local name=$1
    getent passwd "$name" >/dev/null && return 0
    [[ $name =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die "'$name' is not a valid user name (lower case letters, digits, _ and -)."
    warn "There is no user '$name'."
    ask "  Create '$name' now (sudo useradd -m)?" || die "No such user: $name"
    run sudo useradd -m -s /bin/bash "$name"
    if ask "  Give $name sudo rights (add to the wheel group)?"; then run sudo usermod -aG wheel "$name"; fi
    echo "  Set a password for $name:"
    run sudo passwd "$name"
    ok "User $name created"
}

# Users that can log in: regular or systemd-homed UIDs with a real shell.
login_users() {
    # 60001-60513: systemd-homed users
    getent passwd | awk -F: '(($3 >= 1000 && $3 < 60000) || ($3 >= 60001 && $3 <= 60513)) && $7 !~ /(nologin|false)$/ {print $1}' | sort
}

choose_target() {
    local users=() answer="" i
    if [[ -n $USER_ARG ]]; then
        ensure_user "$USER_ARG"; set_target "$USER_ARG"; return 0
    fi

    mapfile -t users < <(login_users)
    printf '\n%sInstall the dotfiles for which user?%s\n' "$c_bold" "$c_off"
    for i in "${!users[@]}"; do
        printf '  %d) %-16s %s%s\n' $((i + 1)) "${users[i]}" \
            "$(getent passwd "${users[i]}" | cut -d: -f6)" \
            "$([[ ${users[i]} == "$USER" ]] && echo "  (you)")"
    done
    echo "  Or type a user name. A name that doesn't exist yet can be created."
    echo "  System settings (packages, login screen, PAM) are shared by all users."
    read_choice "User [number or name]: " '^[a-z_0-9][a-z0-9_-]*$'
    answer=$ANSWER
    if [[ $answer =~ ^[0-9]+$ ]]; then
        ((answer >= 1 && answer <= ${#users[@]})) || die "There is no user number $answer."
        answer=${users[answer-1]}
    fi
    ensure_user "$answer"
    set_target "$answer"
}

# ============================================================================
# System check: what is this machine, and what is already in use?
# ============================================================================
# Everything here is read-only and runs once, before any question. Every
# later decision (drivers, services to leave alone, questions) reads these.
CPU_VENDOR="" VIRT="" IS_LAPTOP=0 ROOT_ENCRYPTED=0 BOOTLOADER="" KERNELS="" EXISTING_DM=""
GPU_AMD=0 GPU_INTEL=0 NVIDIA_MODERN=0 NVIDIA_LEGACY=0 NVIDIA_DRIVER_PKG=""
OTHER_NETMGR="" OTHER_FIREWALL="" OTHER_POWER="" OTHER_TIME="" OTHER_SSH_AGENT=""
SSHD_ACTIVE=0 SSH_PORTS=22 IN_SSH=0 HAS_PULSEAUDIO=0 HAS_JACK2=0 PLASMA=0 SKIP_GNOME_KEYRING=0
ZRAM_EXISTS=0 REFLECTOR_STATE="" OLD_ZSHENV=0 TARGET_SHELL="" GITCONFIG_EXISTS=0 GPG_LEGACY=0
AUTOLOGIN_SDDM="" AUTOLOGIN_GREETD="" AUTOLOGIN_GETTY="" OPEN_PORTS=() DESKTOPS=() GNOME=0
FPRINTD_INSTALLED=0 PAM_SUDO_FP=0 PAM_SDDM_FP=0 PAM_GREETD_FP=0 UFW_ACTIVE=0 SDDM_THEME_BREEZE=0 GCR_ENABLED=0
ARCH=$(uname -m) EXTRA_ENABLED=0 IN_CHROOT=0 MKINIT_HOOKS=""
declare -A INSTALLED_COMP=()

# One pacman and one systemctl call fill these caches; the lookups below are
# then free. If systemctl can't list unit files, fall back to asking per unit.
declare -A PKG_CACHE=() UNIT_CACHE=()
UNIT_CACHE_OK=0
load_pkg_cache() {
    local p
    PKG_CACHE=()
    while IFS= read -r p; do PKG_CACHE[$p]=1; done < <(pacman -Qq 2>/dev/null || true)
}
load_unit_cache() {
    local u _ out
    UNIT_CACHE=()
    # The states for which "systemctl is-enabled" succeeds.
    if out=$(LC_ALL=C systemctl list-unit-files --no-legend --no-pager \
             --state=enabled,enabled-runtime,static,alias,indirect,generated 2>/dev/null); then
        while read -r u _; do [[ -n $u ]] && UNIT_CACHE[$u]=1; done <<< "$out"
        UNIT_CACHE_OK=1
    fi
}
unit_enabled() {
    if ((UNIT_CACHE_OK)); then [[ -n ${UNIT_CACHE[$1]:-} ]]
    else systemctl is-enabled --quiet "$1" 2>/dev/null; fi
}
pkg_installed() { [[ -n ${PKG_CACHE[$1]:-} ]]; }

scan_gpus() {
    local d cls ven dev
    for d in /sys/bus/pci/devices/*; do
        [[ -r $d/class ]] || continue
        cls=$(<"$d/class")
        [[ $cls == 0x03* ]] || continue
        ven=$(<"$d/vendor") dev=$(<"$d/device")
        case $ven in
            0x1002) GPU_AMD=1 ;;
            0x8086) GPU_INTEL=1 ;;
            0x10de)
                # nvidia-open supports Turing (device IDs from 0x1e00) and newer.
                if ((dev >= 0x1e00)); then NVIDIA_MODERN=1; else NVIDIA_LEGACY=1; fi ;;
        esac
    done
    local p
    NVIDIA_DRIVER_PKG=""
    for p in "${!PKG_CACHE[@]}"; do
        if [[ $p =~ ^nvidia(-open)?(-[0-9]+xx)?(-dkms|-lts|-beta)?$ ]]; then NVIDIA_DRIVER_PKG=$p; break; fi
    done
}

# scan_ssh_ports: every port sshd listens on, in SSH_PORTS. Over-allowing is
# safer than locking you out, so all sources are merged: the port of the SSH
# connection this runs in, sshd's effective config (sshd -T, which knows
# about drop-ins and repeated Port lines), every Port line as a fallback,
# and sshd.socket's ListenStream.
scan_ssh_ports() {
    local out p
    local -A seen=()
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        p=${SSH_CONNECTION##* }
        [[ $p =~ ^[0-9]+$ ]] && seen[$p]=1
    fi
    out=$(sudo -n sshd -T 2>/dev/null | awk '$1 == "port" {print $2}' || true)
    if [[ -z $out ]]; then
        out=$(grep -hsE '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf | awk '{print $2}' || true)
    fi
    [[ -n $out ]] || out=22
    out+=$'\n'$(LC_ALL=C systemctl show -p Listen --value sshd.socket 2>/dev/null | grep -oE ':[0-9]+ ' | tr -d ': ' || true)
    while IFS= read -r p; do [[ $p =~ ^[0-9]+$ ]] && seen[$p]=1; done <<< "$out"
    SSH_PORTS=$(printf '%s\n' "${!seen[@]}" | sort -n | paste -sd' ' -)
}

# Ports that accept connections from the network right now, as
# "port/proto|program,program". Loopback-only listeners and DHCP are left out.
scan_ports() {
    local out proto addr port rest procs key
    local -A seen=()
    OPEN_PORTS=()
    ((IN_CHROOT)) && return 0   # ss would list the live system's ports
    out=$(sudo -n env LC_ALL=C ss -Htulnp 2>/dev/null || LC_ALL=C ss -Htuln 2>/dev/null || true)
    while read -r proto _ _ _ addr _ rest; do
        port=${addr##*:} addr=${addr%:*}
        case $addr in 127.*|'[::1]'|::1|*'%lo'|'[::ffff:127.'*) continue ;; esac
        [[ $port =~ ^[0-9]+$ ]] || continue
        case $port in 67|68|546|547) continue ;; esac
        procs=$(grep -o '"[^"]*"' <<< "$rest" | tr -d '"' | sort -u | paste -sd, - || true)
        key="$port/$proto"
        seen[$key]="${seen[$key]:+${seen[$key]},}$procs"
    done <<< "$out"
    OPEN_PORTS=()
    for key in "${!seen[@]}"; do
        procs=$(tr ',' '\n' <<< "${seen[$key]}" | sed '/^$/d' | sort -u | paste -sd, - || true)
        OPEN_PORTS+=("$key|$procs")
    done
    if ((${#OPEN_PORTS[@]})); then mapfile -t OPEN_PORTS < <(printf '%s\n' "${OPEN_PORTS[@]}" | sort -n); fi
}

# mkinit_hooks: the HOOKS of mkinitcpio (the last HOOKS= line wins, drop-ins
# in mkinitcpio.conf.d included), as space-separated words
mkinit_hooks() {
    local line
    line=$(grep -hsE '^[[:space:]]*HOOKS=' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/*.conf | tail -n 1 || true)
    line=${line#*\(}; line=${line%%\)*}
    printf '%s' "${line//[\"\']/}"
}

scan_system() {
    local u k f src
    load_pkg_cache
    load_unit_cache
    grep -qE '^[[:space:]]*\[extra\]' /etc/pacman.conf 2>/dev/null && EXTRA_ENABLED=1
    case $(grep -m1 '^vendor_id' /proc/cpuinfo 2>/dev/null) in
        *AuthenticAMD*) CPU_VENDOR=amd ;;
        *GenuineIntel*) CPU_VENDOR=intel ;;
    esac
    VIRT=$(systemd-detect-virt --vm 2>/dev/null || true)
    [[ $VIRT == none ]] && VIRT=""
    compgen -G '/sys/class/power_supply/BAT*' >/dev/null && IS_LAPTOP=1
    MKINIT_HOOKS=$(mkinit_hooks)
    if ((IN_CHROOT)); then
        # findmnt and lsblk would describe the live system, not this one:
        # an encrypt hook in the initramfs is the best sign here.
        [[ " $MKINIT_HOOKS " == *" sd-encrypt "* || " $MKINIT_HOOKS " == *" encrypt "* ]] && ROOT_ENCRYPTED=1
    else
        src=$(findmnt -nvo SOURCE / 2>/dev/null || true)
        [[ -n $src ]] && lsblk -nso TYPE "$src" 2>/dev/null | grep -qx crypt && ROOT_ENCRYPTED=1
    fi
    if pkg_installed grub && { [[ -f /boot/grub/grub.cfg ]] || sudo -n test -f /boot/grub/grub.cfg 2>/dev/null; }; then
        BOOTLOADER=grub
    elif compgen -G '/boot/loader/loader.conf' >/dev/null || compgen -G '/efi/loader/loader.conf' >/dev/null \
         || compgen -G '/boot/efi/loader/loader.conf' >/dev/null; then
        BOOTLOADER=systemd-boot
    fi
    # Every installed kernel package names itself in its modules folder
    # (also linux-cachyos, linux-xanmod, linux-g14, ...).
    local -A kseen=()
    for f in /usr/lib/modules/*/pkgbase; do
        [[ -r $f ]] || continue
        k=$(<"$f")
        [[ -n $k && -z ${kseen[$k]:-} ]] || continue
        kseen[$k]=1
        KERNELS+="${KERNELS:+ }$k"
    done
    EXISTING_DM=$(current_dm)
    scan_gpus

    if ! unit_enabled NetworkManager.service; then
        for u in systemd-networkd.service iwd.service dhcpcd.service connman.service wicd.service; do
            unit_enabled "$u" && OTHER_NETMGR+="${OTHER_NETMGR:+, }${u%.service}"
        done
        compgen -G '/etc/systemd/system/multi-user.target.wants/netctl*' >/dev/null && OTHER_NETMGR+="${OTHER_NETMGR:+, }netctl"
    fi
    for u in firewalld.service nftables.service iptables.service ip6tables.service; do
        unit_enabled "$u" && OTHER_FIREWALL+="${OTHER_FIREWALL:+, }${u%.service}"
    done
    for u in tlp.service auto-cpufreq.service tuned.service system76-power.service; do
        unit_enabled "$u" && OTHER_POWER+="${OTHER_POWER:+, }${u%.service}"
    done
    if ! unit_enabled systemd-timesyncd.service; then
        for u in chronyd.service ntpd.service openntpd.service; do
            unit_enabled "$u" && OTHER_TIME+="${OTHER_TIME:+, }${u%.service}"
        done
    fi
    if unit_enabled sshd.service || unit_enabled sshd.socket || systemctl is-active --quiet sshd.service 2>/dev/null; then
        SSHD_ACTIVE=1
    fi
    [[ -n ${SSH_CONNECTION:-} ]] && IN_SSH=1
    scan_ssh_ports
    pkg_installed pulseaudio && HAS_PULSEAUDIO=1
    pkg_installed jack2 && HAS_JACK2=1
    pkg_installed plasma-workspace && PLASMA=1
    pkg_installed gnome-shell && GNOME=1
    scan_desktops
    pkg_installed fprintd && FPRINTD_INSTALLED=1
    grep -qsE '^[^#]*pam_fprintd\.so' /etc/pam.d/sudo && PAM_SUDO_FP=1
    grep -qsE '^[^#]*pam_fprintd\.so' /etc/pam.d/sddm && PAM_SDDM_FP=1
    grep -qsE '^[^#]*pam_fprintd\.so' /etc/pam.d/greetd && PAM_GREETD_FP=1
    if unit_enabled ufw.service && grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf; then UFW_ACTIVE=1; fi
    # Every Current= theme line in SDDM's config says breeze (or none at all is set
    # and our 10-theme.conf is already there).
    local themes
    themes=$(grep -hsE '^[[:space:]]*Current[[:space:]]*=' /etc/sddm.conf /etc/sddm.conf.d/*.conf | sed 's/.*=[[:space:]]*//' | sort -u || true)
    [[ $themes == breeze ]] && SDDM_THEME_BREEZE=1
    local id
    for id in "${COMPONENTS[@]}"; do
        first_repo_pkg "$id.txt"
        [[ -n $REPLY ]] && pkg_installed "$REPLY" && INSTALLED_COMP[$id]=1
    done
    if grep -q '^/dev/zram' /proc/swaps 2>/dev/null || [[ -e /etc/systemd/zram-generator.conf ]] \
       || unit_enabled zramswap.service || unit_enabled systemd-swap.service; then
        ZRAM_EXISTS=1
    fi
    if unit_enabled reflector.timer; then
        REFLECTOR_STATE=enabled
    elif LC_ALL=C pacman -Qii reflector 2>/dev/null | grep -q 'MODIFIED.*reflector.conf'; then
        REFLECTOR_STATE=custom
    fi
    grep -qs 'by install.sh' /etc/zsh/zshenv && OLD_ZSHENV=1
    # Existing autologin, per login manager (only the one in charge matters).
    AUTOLOGIN_SDDM=$(grep -lsE '^[[:space:]]*\[Autologin\]' /etc/sddm.conf /etc/sddm.conf.d/*.conf 2>/dev/null \
        | grep -v '/20-autologin.conf$' | xargs -r grep -lE '^[[:space:]]*User[[:space:]]*=[[:space:]]*[^[:space:]]' 2>/dev/null | head -n 1 || true)
    grep -qsE '^[[:space:]]*\[initial_session\]' /etc/greetd/config.toml && AUTOLOGIN_GREETD=/etc/greetd/config.toml
    AUTOLOGIN_GETTY=$(grep -ls -- '--autologin' /etc/systemd/system/getty@tty1.service.d/*.conf 2>/dev/null | head -n 1 || true)
    scan_ports
}

# The part of the check that depends on whose home it is (after choose_target).
scan_user() {
    TARGET_SHELL=$(getent passwd "$TARGET_USER" | cut -d: -f7)
    uexec test -f "$TARGET_HOME/.gitconfig" 2>/dev/null && GITCONFIG_EXISTS=1
    if uexec test -d "$TARGET_HOME/.gnupg" 2>/dev/null && ! uexec test -d "$TARGET_HOME/.local/share/gnupg" 2>/dev/null; then
        GPG_LEGACY=1
        GNUPGHOME_DIR="$TARGET_HOME/.gnupg"
    fi
    # KWallet stores the passwords on Plasma machines; GNOME needs gnome-keyring.
    if pkg_installed kwallet && ! pkg_installed gnome-keyring && ((! GNOME)) \
       && { ((PLASMA)) || uexec test -d "$TARGET_HOME/.local/share/kwalletd" 2>/dev/null; }; then
        SKIP_GNOME_KEYRING=1
    fi
    if uexec bash -c 'ls "$1"/systemd/user/*.wants/gcr-ssh-agent.socket /etc/systemd/user/*.wants/gcr-ssh-agent.socket >/dev/null 2>&1' _ "$CONFIG"; then
        GCR_ENABLED=1
    fi
    scan_ssh_agent
}

# Installed desktop sessions by name (variants such as "(uwsm-managed)" or
# "(Wayland)" merged), with the one running now marked.
scan_desktops() {
    local f name now=${XDG_CURRENT_DESKTOP:-} n
    local -A seen=()
    DESKTOPS=()
    for f in /usr/share/wayland-sessions/*.desktop /usr/share/xsessions/*.desktop; do
        [[ -e $f ]] || continue
        name=$(grep -m1 '^Name=' "$f" | cut -d= -f2-)
        name=${name%% (*}
        [[ -n $name && -z ${seen[$name]:-} ]] || continue
        seen[$name]=1
        n=$name
        case ${now,,} in
            *"${name,,}"*) n+=" (running now)" ;;
            *kde*) [[ $name == Plasma* ]] && n+=" (running now)" ;;
        esac
        DESKTOPS+=("$n")
    done
    return 0
}

# Another SSH agent the target user already relies on (empty if none).
scan_ssh_agent() {
    local h=$TARGET_HOME f tilde='~'
    OTHER_SSH_AGENT=""
    if uexec bash -c 'ls "$1"/.config/systemd/user/*.wants/ssh-agent.* /etc/systemd/user/*.wants/ssh-agent.* >/dev/null 2>&1' _ "$h"; then
        OTHER_SSH_AGENT="ssh-agent (systemd)"
    fi
    for f in "$h/.gnupg/gpg-agent.conf" "$h/.local/share/gnupg/gpg-agent.conf"; do
        if uexec grep -qs '^[[:space:]]*enable-ssh-support' "$f"; then OTHER_SSH_AGENT="gpg-agent (enable-ssh-support)"; fi
    done
    for f in "$h/.bashrc" "$h/.bash_profile" "$h/.profile" "$h/.zshrc" "$h/.zprofile"; do
        if uexec grep -qsE 'keychain|ssh-agent|SSH_AUTH_SOCK' "$f"; then OTHER_SSH_AGENT="${OTHER_SSH_AGENT:-set up in ${f/#$h/$tilde}}"; fi
    done
    if ((! OTHER && ! IN_SSH)) && [[ -n ${SSH_AUTH_SOCK:-} && $SSH_AUTH_SOCK != */gcr/ssh ]]; then
        OTHER_SSH_AGENT="${OTHER_SSH_AGENT:-the agent at $SSH_AUTH_SOCK}"
    fi
    return 0
}

gpu_summary() {
    local g=()
    [[ -n $VIRT ]] && { echo "virtual ($VIRT)"; return; }
    ((GPU_AMD)) && g+=("AMD")
    ((GPU_INTEL)) && g+=("Intel")
    ((NVIDIA_MODERN)) && g+=("NVIDIA$([[ -n $NVIDIA_DRIVER_PKG ]] && echo " (driver $NVIDIA_DRIVER_PKG already installed)" || echo " (nvidia-open)")")
    ((NVIDIA_LEGACY && ! NVIDIA_MODERN)) && g+=("NVIDIA, older than Turing (open nouveau driver; proprietary: nvidia-580xx-dkms from the AUR)")
    ((${#g[@]})) || g=("none found")
    local IFS=,; echo "${g[*]}"
}

# Things that already do a job this installer would set up: they stay as they are.
left_alone_notes() {
    [[ -n $OTHER_NETMGR ]] && echo "Network: $OTHER_NETMGR manages the network, so NetworkManager is installed but not enabled."
    [[ -n $OTHER_FIREWALL ]] && echo "Firewall: $OTHER_FIREWALL is active, so ufw is not enabled."
    [[ -n $OTHER_POWER ]] && echo "Power: $OTHER_POWER is enabled, so power-profiles-daemon is not (the lid binds' power profiles won't switch)."
    [[ -n $OTHER_TIME ]] && echo "Time: $OTHER_TIME keeps the clock, so systemd-timesyncd is not enabled."
    ((ZRAM_EXISTS)) && echo "Swap: zram is already set up, so the zram config is not installed."
    [[ $REFLECTOR_STATE == enabled ]] && echo "Mirrors: reflector.timer is already enabled; its settings are kept."
    [[ $REFLECTOR_STATE == custom ]] && echo "Mirrors: your reflector.conf is customised and is kept."
    ((SKIP_GNOME_KEYRING)) && echo "Passwords: KWallet is in use, so gnome-keyring is not installed (Hyprland apps use KWallet)."
    ((GPG_LEGACY)) && echo "GPG: your keys are in ~/.gnupg, which stays in use; its config files are not replaced."
    [[ -n $NVIDIA_DRIVER_PKG ]] && echo "NVIDIA: driver $NVIDIA_DRIVER_PKG is already installed and is left as it is."
    local al
    al=$(autologin_existing)
    [[ -n $al ]] && echo "Autologin is already set in $al and is left as it is."
    ((FPRINTD_INSTALLED)) && echo "Fingerprint: fprintd is already installed$( ((PAM_SUDO_FP)) && echo ", and sudo already accepts fingerprints")."
    ((UFW_ACTIVE)) && echo "Firewall: ufw is already active; its rules are kept."
    ((SDDM_THEME_BREEZE)) && echo "SDDM already uses the Breeze theme."
    ((GCR_ENABLED)) && echo "SSH agent: gcr-ssh-agent is already enabled."
    return 0
}

desktops_text() {
    if ((${#DESKTOPS[@]} == 0)); then echo "none installed"; return 0; fi
    local out="" d
    for d in "${DESKTOPS[@]}"; do out+="${out:+, }$d"; done
    echo "$out"
}

machine_kind() {
    if [[ -n $VIRT ]]; then echo "virtual machine ($VIRT)"
    elif ((IS_LAPTOP)); then echo laptop
    else echo desktop
    fi
}

show_system_check() {
    printf '\n%sSystem check%s\n' "$c_bold" "$c_off"
    printf '  %-15s %s\n' "CPU:" "${CPU_VENDOR:-unknown} ($ARCH)" \
        "Graphics:" "$(gpu_summary)" \
        "Machine:" "$(machine_kind)" \
        "Kernels:" "${KERNELS:-unknown}" \
        "Boot loader:" "${BOOTLOADER:-not detected}" \
        "Root disk:" "$( ((ROOT_ENCRYPTED)) && echo "encrypted (LUKS)" || echo "not encrypted")" \
        "Login manager:" "${EXISTING_DM:-none}" \
        "Desktops:" "$(desktops_text)"
    ((EXTRA_ENABLED)) || warn "The [extra] repository is not enabled in /etc/pacman.conf; most packages come from it."
    [[ $ARCH == x86_64 ]] || warn "Arch Linux supports x86_64; on $ARCH, multilib, CPU microcode and some packages are skipped or may be missing."
    local notes line
    notes=$(left_alone_notes)
    if [[ -n $notes ]]; then
        echo "  Already in place, left alone:"
        while IFS= read -r line; do echo "    - $line"; done <<< "$notes"
    fi
}

# Packages for the GPU(s) found; 32-bit versions when Steam is selected.
gpu_packages() {
    local lib32=0 k
    selected apps && app_chosen steam && lib32=1
    if [[ -n $VIRT ]]; then printf '%s\n' mesa; return 0; fi
    if ((GPU_AMD || GPU_INTEL || NVIDIA_LEGACY)); then
        printf '%s\n' mesa
        ((lib32)) && printf '%s\n' lib32-mesa
    fi
    if ((GPU_AMD)); then printf '%s\n' vulkan-radeon; ((lib32)) && printf '%s\n' lib32-vulkan-radeon; fi
    if ((GPU_INTEL)); then printf '%s\n' vulkan-intel intel-media-driver; ((lib32)) && printf '%s\n' lib32-vulkan-intel; fi
    if ((NVIDIA_LEGACY && ! NVIDIA_MODERN)); then printf '%s\n' vulkan-nouveau; fi
    if ((NVIDIA_MODERN)) && [[ -z $NVIDIA_DRIVER_PKG ]]; then
        if [[ $KERNELS == linux ]]; then
            printf '%s\n' nvidia-open
        else
            printf '%s\n' nvidia-open-dkms
            for k in $KERNELS; do printf '%s\n' "$k-headers"; done
        fi
        printf '%s\n' nvidia-utils egl-wayland libva-nvidia-driver
        ((lib32)) && printf '%s\n' lib32-nvidia-utils
    fi
    return 0
}

vm_packages() {
    case $VIRT in
        kvm|qemu)  printf '%s\n' qemu-guest-agent; selected hyprland && printf '%s\n' spice-vdagent ;;
        oracle)    if selected hyprland; then printf '%s\n' virtualbox-guest-utils; else printf '%s\n' virtualbox-guest-utils-nox; fi ;;
        vmware)    printf '%s\n' open-vm-tools ;;
        microsoft) printf '%s\n' hyperv ;;
    esac
    return 0
}

vm_units() {
    local u
    case $VIRT in
        oracle) echo vboxservice.service ;;
        vmware) echo vmtoolsd.service vmware-vmblock-fuse.service ;;
        microsoft)
            # hyperv's daemons; the file-copy one was renamed with kernel 6.10,
            # so only the units the installed package ships are named.
            for u in hv_kvp_daemon.service hv_vss_daemon.service hv_fcopy_uio_daemon.service hv_fcopy_daemon.service; do
                if ((DRY_RUN)) || [[ -f /usr/lib/systemd/system/$u ]]; then echo "$u"; fi
            done ;;
    esac
}


# ============================================================================
# 0. Preflight
# ============================================================================
# A root-owned checkout or home folders left root-owned by an earlier sudo:
# offer to fix them.
check_permissions() {
    local bad d
    bad=$(find "$DOTFILES" \( ! -readable -o \( -type d ! -executable \) \) -print -quit 2>/dev/null || true)
    if [[ -n $bad ]]; then
        warn "$USER can't read parts of $DOTFILES (for example $bad)."
        if ((! DRY_RUN)) && ask "  Fix it (sudo chown -R $USER: and chmod -R u+rwX on the repository)?"; then
            sudo chown -R "$USER:" "$DOTFILES" && chmod -R u+rwX "$DOTFILES"
            ok "Repository permissions fixed"
        else
            die "Can't continue without read access to the repository."
        fi
    fi
    getent passwd "$TARGET_USER" >/dev/null || return 0   # user still to be created (dry run)
    local h=$TARGET_HOME owner
    for d in "$h/.cache" "$CONFIG" "$h/.local" "$h/.local/share" "$h/.local/state" "$h/Documents"; do
        uexec test -e "$d" 2>/dev/null || continue
        owner=$(uexec stat -c %U "$d" 2>/dev/null || true)
        [[ $owner == "$TARGET_USER" ]] && uexec test -w "$d" && continue
        warn "$d is not owned by or writable for $TARGET_USER (left over from a sudo command?)."
        if ((! DRY_RUN)) && ask "  Fix it (sudo chown -R $TARGET_USER: $d)?"; then
            sudo chown -R "$TARGET_USER:$TARGET_GROUP" "$d"
            ok "Fixed $d"
        else
            die "Can't install into $d."
        fi
    done
}

# is_arch: Arch Linux or a distribution based on it, from /etc/os-release
is_arch() {
    local f=/etc/os-release
    [[ -r $f ]] || f=/usr/lib/os-release
    [[ -r $f ]] || return 1
    # A subshell, so the os-release variables don't leak into this script.
    # shellcheck disable=SC1090  # os-release is plain KEY=value
    ( ID="" ID_LIKE=""; . "$f"; [[ $ID == arch || " $ID_LIKE " == *" arch "* ]] )
}

preflight() {
    [[ $EUID -ne 0 ]] || die "Run this as your normal user, not root (no sudo in front)."
    is_arch || die "This script is for Arch Linux (or a distribution based on it: ID or ID_LIKE=arch in /etc/os-release)."
    if systemd-detect-virt --container --quiet 2>/dev/null; then
        die "Containers are not supported: this needs a booted Arch system (or arch-chroot into one)."
    fi
    if systemd-detect-virt --chroot --quiet 2>/dev/null; then
        IN_CHROOT=1
        warn "Running in a chroot: open ports aren't scanned, ufw is enabled for the next boot instead of now, and user services are linked by hand."
    fi
    command -v sudo >/dev/null || die "sudo is required: as root, pacman -S sudo, then add your user to wheel (EDITOR=nano visudo)."
    [[ -d $DOTFILES/config/hypr && -d $DOTFILES/packages && -d $DOTFILES/system ]] \
        || die "Can't find config/, packages/ and system/ next to install.sh."
    # A dry run changes nothing, so these only warn there.
    if ((DO_PACKAGES)); then
        if [[ -e /var/lib/pacman/db.lck ]]; then
            local lock="pacman is locked (/var/lib/pacman/db.lck). Wait for the other pacman to finish; if none is running: sudo rm /var/lib/pacman/db.lck"
            if ((DRY_RUN)); then warn "$lock"; else die "$lock"; fi
        fi
        if ! getent ahosts archlinux.org >/dev/null 2>&1; then
            warn "archlinux.org can't be resolved: no network? Packages will fail to download."
            ((DRY_RUN)) || ask "  Continue anyway?" || die "Connect to the network (nmtui or iwctl), then run install.sh again."
        fi
    fi

    # Every config folder must belong to a component, or it would never be installed.
    local dir name id found
    for dir in "$DOTFILES"/config/*/; do
        name=$(basename "$dir") found=0
        for id in "${COMPONENTS[@]}"; do
            [[ " ${C_CONFIGS[$id]:-} " == *" $name "* ]] && found=1
        done
        ((found)) || warn "config/$name is not part of any component and will not be installed."
    done
}

# Keybinds that won't work with the current selection (only matters when
# the Hyprland config is installed).
missing_binds() {
    selected hyprland || return 0
    local id
    for id in "${COMPONENTS[@]}"; do
        if ! selected "$id" && [[ -n ${C_OFF_NOTE[$id]:-} ]]; then echo "${C_OFF_NOTE[$id]}"; fi
    done
    return 0
}

# Existing files and folders that will be moved to the backup and replaced.
replaced_items() {
    local id name tilde='~'
    local cfg_d=${CONFIG/#$TARGET_HOME/$tilde} gpg_d=${GNUPGHOME_DIR/#$TARGET_HOME/$tilde} scr_d=${SCRIPTS_DIR_ANS/#$TARGET_HOME/$tilde}
    for id in "${COMPONENTS[@]}"; do
        selected "$id" || continue
        for name in ${C_CONFIGS[$id]:-}; do
            uexec test -e "$CONFIG/$name" 2>/dev/null && echo "$cfg_d/$name"
        done
    done
    if selected cli && [[ $ANS_GITCONFIG == move ]]; then echo "~/.gitconfig"; fi
    if selected nvim-ide && uexec test -e "$CONFIG/.luacheckrc" 2>/dev/null; then echo "$cfg_d/.luacheckrc"; fi
    if selected ssh-gpg && ((! GPG_LEGACY)); then
        for name in gpg.conf gpg-agent.conf; do
            uexec test -e "$GNUPGHOME_DIR/$name" 2>/dev/null && echo "$gpg_d/$name"
        done
    fi
    if selected scripts && [[ -n $SCRIPTS_DIR_ANS ]] && scripts_dir_foreign "$SCRIPTS_DIR_ANS"; then
        echo "$scr_d (moved to the backup, replaced by the clone)"
    fi
    if selected zsh && uexec test -e "$TARGET_HOME/.zshrc" 2>/dev/null; then echo "~/.zshrc stays, but zsh reads ~/.config/zsh/.zshrc instead"; fi
    return 0
}

print_list() {   # print_list TITLE TEXT: a bullet list, nothing if TEXT is empty
    [[ -n $2 ]] || return 0
    local line
    echo
    echo "$1"
    while IFS= read -r line; do echo "  - $line"; done <<< "$2"
}

confirm_selection() {
    local id names=() apps=() i
    while true; do
        if selected apps && ((! APPS_CHOSEN)); then choose_apps; fi
        collect_answers
        names=() apps=()
        for id in "${COMPONENTS[@]}"; do selected "$id" && names+=("$id"); done
        for i in "${!APP_NAME[@]}"; do app_on "$i" && apps+=("${APP_NAME[i]}"); done
        ((${#names[@]})) || die "Nothing selected."
        cat <<EOF

${c_bold}Summary${c_off}
Dotfiles:        $DOTFILES
Installing for:  $TARGET_USER ($TARGET_HOME)$( ((OTHER)) && echo "  - not you: files are written with sudo -u $TARGET_USER")
Install type:    $PROFILE
Components:      ${names[*]}$( ((DO_PACKAGES)) || echo " (packages skipped: --no-packages)")
Scripts:         $(selected scripts && [[ -n $SCRIPTS_DIR_ANS ]] && echo "$SCRIPTS_REPO -> $SCRIPTS_DIR_ANS" || echo "none")
Extra apps:      $( ((${#apps[@]})) && echo "${apps[*]}" || echo "none")
Backups go to:   $BACKUP_DIR (with restore.sh to undo)
Log file:        $LOG$( ((DRY_RUN)) && echo $'\nDRY RUN: nothing will be changed.')
EOF
        print_list "Your answers:" "$(answers_summary)"
        print_list "Existing files that will be replaced (moved to the backup):" "$(replaced_items)"
        print_list "Already in place, left alone:" "$(left_alone_notes)"
        print_list "Left out, so note:" "$(missing_binds)"
        ((DO_PACKAGES)) && print_list "Packages:" "pacman -Syu upgrades the whole system along with the new packages (Arch requires that); a reboot may be needed afterwards."
        echo
        read_choice "c = start installing, m = change components, s = scripts folder, a = change extra apps, r = answer the questions again, q = quit: " '^[cmsarq]$'
        case $ANSWER in
            c) return 0 ;;
            q) exit 0 ;;
            m) choose_components ;;
            s) enable_comp scripts; MSGS=(); SCRIPTS_DIR_ANS="" ;;
            a) enable_comp apps; MSGS=(); APPS_CHOSEN=0; ANS_CLAUDE="" ;;
            r) reset_answers ;;
        esac
    done
}


# On any exit (also a failure halfway): restore.sh for what was backed up so
# far, stop the sudo keep-alive, remove the staged copy.
cleanup() {
    write_restore_script 2>/dev/null || warn "Could not write restore.sh; backups are in $BACKUP_DIR"
    sudo_keepalive_stop
    [[ -n ${STAGE:-} ]] && rm -rf "$STAGE"
    [[ -n ${PARU_BUILD:-} ]] && rm -rf "$PARU_BUILD"
    return 0
}

SUDO_KEEPALIVE=""
sudo_keepalive_start() {
    ((DRY_RUN)) && return 0
    [[ -z $SUDO_KEEPALIVE ]] || return 0
    while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
    SUDO_KEEPALIVE=$!
}
sudo_keepalive_stop() {
    [[ -n $SUDO_KEEPALIVE ]] && kill "$SUDO_KEEPALIVE" 2>/dev/null
    SUDO_KEEPALIVE=""
    return 0
}
# sudo_drop / sudo_resume: around code from the internet (AUR builds, the
# Claude Code installer), so it can't use the cached sudo login silently.
sudo_drop()   { ((DRY_RUN)) && return 0; sudo_keepalive_stop; sudo -k; }
sudo_resume() { ((DRY_RUN)) && return 0; sudo -v && sudo_keepalive_start; }

start_session() {
    ((DRY_RUN)) && return 0
    mkdir -p "${LOG%/*}"
    (umask 077; : >> "$LOG"); chmod 600 "$LOG"
    exec > >(tee -a "$LOG") 2>&1   # copy all output to the log file
    sudo -v
    sudo_keepalive_start
    trap cleanup EXIT

    # Another user can't read this checkout (home folders are 700), so their
    # files come from a staged copy of only what they need, readable by their
    # group alone.
    if ((OTHER)); then
        STAGE=$(mktemp -d)
        cp -r "$DOTFILES/config" "$DOTFILES/home" "$DOTFILES/.luacheckrc" "$STAGE/"
        install -Dm644 "$DOTFILES/system/hypr-nvidia.lua" "$STAGE/system/hypr-nvidia.lua"
        sudo chgrp -R "$TARGET_GROUP" "$STAGE"
        chmod -R u+rwX,g+rX,g-w,o-rwx "$STAGE"
        SRC=$STAGE
    fi
}

# ============================================================================
# 1. Packages (official repositories, then AUR)
# ============================================================================
# enable_repo NAME WHY: uncomment [NAME] and its Include line in pacman.conf
enable_repo() {
    grep -qE "^[[:space:]]*\[$1\]" /etc/pacman.conf && return 0
    step "Enabling the [$1] repository ($2)"
    if ! grep -qE "^#[[:space:]]*\[$1\][[:space:]]*$" /etc/pacman.conf; then
        die "No [$1] section (commented or not) in /etc/pacman.conf. Add it by hand: [$1] / Include = /etc/pacman.d/mirrorlist"
    fi
    backup_system /etc/pacman.conf
    # Only the [NAME] line and the Include line right below it.
    run sudo sed -i -E "/^#[[:space:]]*\[$1\][[:space:]]*\$/{s/^#[[:space:]]*//;n;s/^#[[:space:]]*(Include)/\1/}" /etc/pacman.conf
    if ((! DRY_RUN)) && ! grep -A1 -E "^\[$1\]" /etc/pacman.conf | grep -qE '^[[:space:]]*Include'; then
        die "[$1] is uncommented but has no Include line below it. Add one by hand: Include = /etc/pacman.d/mirrorlist"
    fi
    ok "[$1] enabled (old file: /etc/pacman.conf.dotfiles.bak)"
}

# aur_build NAME: clone NAME from the AUR, install its dependencies with
# pacman, build it with the sudo login dropped, install it. 0 on success.
aur_build() {
    local name=$1 build deps pkg
    build=$(mktemp -d); PARU_BUILD=$build
    if ! git clone --depth 1 "https://aur.archlinux.org/$name.git" "$build/$name"; then
        rm -rf "$build"; warn "Could not download $name from the AUR (network?)."; return 1
    fi
    deps=$(cd "$build/$name" && makepkg --printsrcinfo \
        | awk -v a="$ARCH" '$1 == "depends" || $1 == "makedepends" || $1 == "depends_" a || $1 == "makedepends_" a {sub(/[<>=].*/, "", $3); print $3}')
    # shellcheck disable=SC2086  # one package name per word
    [[ -z $deps ]] || sudo pacman -S --needed --noconfirm --asdeps $deps
    sudo_drop
    if ! (cd "$build/$name" && makepkg --noconfirm --clean); then
        rm -rf "$build"; sudo_resume; warn "Building $name failed (see the output above)."; return 1
    fi
    pkg=$(cd "$build/$name" && makepkg --packagelist | grep -v -- '-debug-' | head -n 1)
    sudo pacman -U --noconfirm "$pkg"
    sudo -k
    rm -rf "$build"
}

# ensure_paru: install paru-bin from the AUR (a prebuilt binary: no Rust
# toolchain, no long compile). If that paru can't run (it is linked against
# one libalpm version and lags behind a new pacman for a while), build paru
# from source instead.
ensure_paru() {
    if command -v paru >/dev/null && paru --version >/dev/null 2>&1; then ok "paru already installed"; return 0; fi
    step "Installing paru (AUR helper)"
    if ! command -v makepkg >/dev/null || ! command -v git >/dev/null; then
        run sudo pacman -S --needed --noconfirm base-devel git
    fi
    if ((DRY_RUN)); then
        run "build paru-bin from the AUR (makepkg without sudo, then sudo pacman -U); paru from source if paru-bin can't run"
        return 0
    fi
    if aur_build paru-bin && paru --version >/dev/null 2>&1; then ok "paru installed (paru-bin)"; return 0; fi
    warn "paru-bin doesn't work with this pacman; building paru from source (takes a few minutes)."
    if pkg_installed_now paru-bin; then sudo pacman -Rdd --noconfirm paru-bin; fi
    if ! { aur_build paru && paru --version >/dev/null 2>&1; }; then die "Could not install paru."; fi
    ok "paru installed (built from source)"
}
pkg_installed_now() { pacman -Q "$1" >/dev/null 2>&1; }

# check_targets REPO_PKGS...: run after the package databases are synced.
# Stops on names the repositories don't know (renamed or removed upstream).
# Leaves out, with a note, packages that conflict with something installed
# (other than the PulseAudio/JACK2 replacements you agreed to) and packages
# you pinned with IgnorePkg. The packages to install end up in TARGETS.
TARGETS=()
# conflict_pairs: "name|conflicts" lines from pacman -Si/-Qi output (LC_ALL=C)
conflict_pairs() {
    awk '/^Name / {sub(/^[^:]*: /, ""); n = $0} /^Conflicts With / {sub(/^[^:]*: /, ""); if ($0 != "None") print n "|" $0}'
}
check_targets() {
    local p n c line err out missing=() dropped=() name conf
    local -A tgt=() bad=()
    for p in "$@"; do tgt[$p]=1; done
    err=$(mktemp)
    # Real names first; whatever -Si doesn't know may still be a group or a
    # provided name, which -Sp resolves.
    out=$(LC_ALL=C pacman -Si "$@" 2>"$err" || true)
    while IFS= read -r p; do
        [[ -n $p ]] || continue
        LC_ALL=C pacman -Sp --print-format %n "$p" >/dev/null 2>&1 || missing+=("$p")
    done < <(sed -n "s/^error: package '\(.*\)' was not found$/\1/p" "$err")
    rm -f "$err"
    if ((${#missing[@]})); then
        die "Not in the repositories (renamed or removed?): ${missing[*]}. Fix packages/*.txt, then run install.sh again."
    fi
    # name|conflicts, for the targets (-Si) and for what is installed (-Qi).
    while IFS='|' read -r name conf; do
        for c in $conf; do
            c=${c%%[<>=]*}
            [[ $c != "$name" ]] && pkg_installed "$c" && [[ -z ${tgt[$c]:-} ]] && bad[$name]="$c"
        done
    done < <(conflict_pairs <<< "$out")
    while IFS='|' read -r name conf; do
        [[ -z ${tgt[$name]:-} ]] || continue
        for c in $conf; do
            c=${c%%[<>=]*}
            [[ -n ${tgt[$c]:-} ]] && bad[$c]="$name"
        done
    done < <(LC_ALL=C pacman -Qi 2>/dev/null | conflict_pairs)
    # The replacements you agreed to are not conflicts to avoid.
    [[ $ANS_PULSE == 1 ]] && unset 'bad[pipewire-pulse]'
    [[ $ANS_JACK == 1 ]] && unset 'bad[pipewire-jack]'
    local ignored
    ignored=$(pacman-conf IgnorePkg 2>/dev/null || true)
    TARGETS=()
    for p in "$@"; do
        if [[ -n ${bad[$p]:-} ]]; then
            dropped+=("$p (conflicts with installed ${bad[$p]})"); continue
        fi
        if pkg_installed "$p" && [[ -n $ignored ]]; then
            while IFS= read -r line; do
                # IgnorePkg entries may be globs.
                # shellcheck disable=SC2053
                if [[ -n $line && $p == $line ]]; then dropped+=("$p (pinned with IgnorePkg in pacman.conf)"); continue 2; fi
            done <<< "$ignored"
        fi
        TARGETS+=("$p")
    done
    for n in "${dropped[@]}"; do warn "Left out: $n"; done
    return 0
}

install_packages() {
    local id p repo=() aur=() keep=() extra_args=()
    for id in "${COMPONENTS[@]}"; do
        selected "$id" || continue
        while IFS= read -r p; do
            if [[ $p == aur:* ]]; then aur+=("${p#aur:}"); else repo+=("$p"); fi
        done < <(read_list "$id.txt")
    done
    if selected gpu; then while IFS= read -r p; do repo+=("$p"); done < <(gpu_packages); fi
    if selected vm-guest; then while IFS= read -r p; do repo+=("$p"); done < <(vm_packages); fi
    if selected apps; then
        while IFS= read -r p; do
            if [[ $p == aur:* ]]; then aur+=("${p#aur:}"); else repo+=("$p"); fi
        done < <(app_packages)
    fi
    if selected hardware && [[ -z $VIRT && $ARCH == x86_64 ]]; then
        case $CPU_VENDOR in amd) repo+=(amd-ucode) ;; intel) repo+=(intel-ucode) ;; esac
    fi

    # pam_fde_boot_pw only where it can work (see want_fde_pam).
    keep=()
    for p in "${aur[@]}"; do
        [[ $p == pam-fde-boot-pw-git ]] && ! want_fde_pam && continue
        keep+=("$p")
    done
    aur=("${keep[@]}") keep=()

    # Leave out what would replace or duplicate something already in use.
    for p in "${repo[@]}"; do
        case $p in
            gnome-keyring) ((SKIP_GNOME_KEYRING)) && continue ;;
            pipewire-pulse) [[ $HAS_PULSEAUDIO == 1 && $ANS_PULSE != 1 ]] && continue ;;
            pipewire-jack) [[ $HAS_JACK2 == 1 && $ANS_JACK != 1 ]] && continue ;;
            steam|lib32-*) [[ $ARCH == x86_64 ]] || continue ;;
        esac
        keep+=("$p")
    done
    repo=("${keep[@]}")
    # pacman --noconfirm answers "no" to "remove the conflicting package?";
    # --ask 4 answers yes, which is what you chose for PulseAudio/JACK2.
    if [[ $ANS_PULSE == 1 || $ANS_JACK == 1 ]]; then extra_args=(--ask 4); fi
    if ((! EXTRA_ENABLED)) && [[ $ANS_EXTRA == 1 ]]; then enable_repo extra "most packages"; EXTRA_ENABLED=1; fi
    if selected apps && app_chosen steam; then
        if [[ $ARCH == x86_64 ]]; then enable_repo multilib "needed for steam"
        else warn "Steam needs [multilib], which exists only on x86_64: skipped."; fi
    fi

    # New microcode only needs the boot menu regenerated when the initramfs
    # doesn't carry it (mkinitcpio's microcode hook). A new NVIDIA driver
    # doesn't change the kernel command line, so it never does.
    if [[ " $MKINIT_HOOKS " != *" microcode "* ]]; then
        for p in "${repo[@]}"; do
            case $p in amd-ucode|intel-ucode) pkg_installed "$p" || BOOT_CHANGED=1 ;; esac
        done
    fi

    if ((${#repo[@]})); then
        mapfile -t repo < <(printf '%s\n' "${repo[@]}" | sort -u)
        step "Installing ${#repo[@]} packages from the official repositories"
        # A fresh keyring first: an old install image otherwise fails on new signatures.
        run sudo pacman -Sy --needed --noconfirm archlinux-keyring
        # Checked against the freshly synced databases, before anything changes.
        check_targets "${repo[@]}"
        repo=("${TARGETS[@]}")
        run sudo pacman -Su --needed --noconfirm "${extra_args[@]}" "${repo[@]}"
        ok "${#repo[@]} packages installed or already present"
    fi
    if ((${#aur[@]})); then
        mapfile -t aur < <(printf '%s\n' "${aur[@]}" | sort -u)
        ensure_paru
        step "Installing AUR packages"
        # Built with the sudo login dropped; paru asks for the password to install.
        sudo_drop
        if run paru -S --needed --noconfirm --batchinstall "${aur[@]}"; then
            ok "AUR: ${aur[*]}"
        else
            warn "Some AUR packages failed: ${aur[*]}. Retry later: paru -S ${aur[*]}"
        fi
        sudo_resume
    fi
    ((DRY_RUN)) || load_pkg_cache
}


# ============================================================================
# 2. User configuration files
# ============================================================================
# backup_path PATH: move an existing file or folder into $BACKUP_DIR, which
# leaves the target empty for a clean copy. restore.sh moves it back.
BACKED_UP=()     # paths relative to the target's home
SYS_BACKUPS=()   # "original|backup" for files in /etc and /boot
backup_path() {
    local target=$1
    uexec test -e "$target" -o -L "$target" 2>/dev/null || return 0
    local rel=${target#"$TARGET_HOME"/}
    urun mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
    urun mv "$target" "$BACKUP_DIR/$rel"
    BACKED_UP+=("$rel")
    warn "Backed up $target"
}

# backup_system FILE: keep FILE.dotfiles.bak (the first time only) before changing it
backup_system() {
    [[ -e $1 ]] || return 0
    if ((DRY_RUN)); then run "keep $1.dotfiles.bak (if missing)"
    elif ! sudo test -e "$1.dotfiles.bak"; then sudo cp -p "$1" "$1.dotfiles.bak"; fi
    SYS_BACKUPS+=("$1|$1.dotfiles.bak")
}

# restore.sh in the backup folder: puts every moved file back, and lists the
# system files that were changed.
write_restore_script() {
    ((${#BACKED_UP[@]} || ${#SYS_BACKUPS[@]})) || return 0
    local tmp rel pair
    tmp=$(mktemp)
    {
        echo '#!/usr/bin/env bash'
        echo "# Undo the dotfiles install of $STAMP for $TARGET_USER."
        echo "# Run as $TARGET_USER:  bash restore.sh"
        echo '# Files the install put in their place are moved to ./replaced/.'
        echo 'set -euo pipefail'
        echo 'cd "$(dirname "$0")"'
        printf 'H=%q\n' "$TARGET_HOME"
        echo 'restore() {'
        echo '    if [[ -e $H/$1 || -L $H/$1 ]]; then mkdir -p "replaced/$(dirname "$1")"; mv "$H/$1" "replaced/$1"; fi'
        echo '    mkdir -p "$H/$(dirname "$1")"; mv "$1" "$H/$1"; echo "restored ~/$1"'
        echo '}'
        for rel in "${BACKED_UP[@]}"; do printf 'restore %q\n' "$rel"; done
        if ((${#SYS_BACKUPS[@]})); then
            echo
            echo 'echo "System files changed by the install (restore by hand if needed):"'
            for pair in "${SYS_BACKUPS[@]}"; do
                printf 'echo %q\n' "  sudo cp ${pair#*|} ${pair%%|*}"
            done
        fi
    } > "$tmp"
    if ((DRY_RUN)); then
        run "write $BACKUP_DIR/restore.sh"
    else
        chmod 644 "$tmp"
        urun install -Dm755 "$tmp" "$BACKUP_DIR/restore.sh"
    fi
    rm -f "$tmp"
}


# Rewrite /home/<name> paths in the deployed configs to the target home
# (some apps store absolute paths). Comment lines and <placeholders> are kept.
generalise_home_paths() {
    (($#)) || return 0
    local files
    if ((DRY_RUN)); then
        files=$(grep -rlE '^[^#]*/home/[^/[:space:]"'\''<>]+' "$@" 2>/dev/null || true)
    else
        files=$(uexec grep -rlE '^[^#]*/home/[^/[:space:]"'\''<>]+' "$@" 2>/dev/null || true)
    fi
    [[ -n $files ]] || return 0
    local f
    while IFS= read -r f; do
        urun sed -i -E "/^[[:space:]]*#/!s#/home/[^/[:space:]\"'<>]+#${TARGET_HOME}#g" "$f"
    done <<< "$files"
    ok "Rewrote /home/<name> paths to $TARGET_HOME in $(wc -l <<< "$files") file(s)"
}

deploy_configs() {
    local id name deployed=() sources=()
    for id in "${COMPONENTS[@]}"; do
        selected "$id" && [[ -n ${C_CONFIGS[$id]:-} ]] || continue
        [[ ${#deployed[@]} -gt 0 ]] || { step "Installing configuration files into $CONFIG"; urun mkdir -p "$CONFIG"; }
        for name in ${C_CONFIGS[$id]}; do
            backup_path "$CONFIG/$name"
            deploy_tree "$SRC/config/$name" "$CONFIG/$name"
            deployed+=("$CONFIG/$name") sources+=("$DOTFILES/config/$name")
            ok "$name"
        done
    done
    if ((DRY_RUN)); then
        generalise_home_paths "${sources[@]}"   # show what would be rewritten
    else
        generalise_home_paths "${deployed[@]}"
    fi
}

# ============================================================================
# 3. Setup steps, one per component (run in component order)
# ============================================================================
setup_hyprland() {
    step "Creating folders the configs expect"
    local h=$TARGET_HOME
    urun mkdir -p "$h/.local/share/python" "$h/.local/state/zsh" \
                  "$h/.cache/zsh" "$h/Videos/Recordings" "$h/.local/bin"
    if command -v xdg-user-dirs-update >/dev/null; then urun xdg-user-dirs-update; fi
    ok "XDG user folders, history and recording folders"
    # Plasma keeps its own application menu; use it so both desktops agree.
    if ((PLASMA)); then
        urun sed -i 's/hl.env("XDG_MENU_PREFIX", "arch-")/hl.env("XDG_MENU_PREFIX", "plasma-")/' "$CONFIG/hypr/config/environment.lua"
        ok "Application menu: Plasma's (plasma-applications.menu)"
    fi
    # hyprpolkitagent is started by Hyprland's autostart now. An earlier version
    # of this installer enabled it for every graphical session; undo that.
    local old="$CONFIG/systemd/user/graphical-session.target.wants/hyprpolkitagent.service"
    if uexec test -L "$old" 2>/dev/null; then
        urun rm -f "$old"
        ok "hyprpolkitagent no longer starts in other desktops' sessions"
    fi
}

setup_gpu() {
    step "Graphics drivers"
    info "Detected: $(gpu_summary)"
    if ((NVIDIA_LEGACY && ! NVIDIA_MODERN)); then
        warn "This NVIDIA GPU is older than Turing: the official repos have no driver for it, so the open nouveau driver is used." \
             "For NVIDIA's own driver install nvidia-580xx-dkms (and nvidia-580xx-utils) from the AUR yourself."
    fi
    ((NVIDIA_MODERN)) || return 0
    # NVIDIA settings for Hyprland, in their own file (loaded only if present).
    if selected hyprland; then
        if ((GPU_AMD || GPU_INTEL)); then
            info "Hybrid graphics (integrated GPU + NVIDIA): Hyprland renders on the integrated GPU." \
                 "Apps can be run on the NVIDIA GPU with: prime-run <app> (package nvidia-prime)."
        else
            urun install -Dm644 "$SRC/system/hypr-nvidia.lua" "$CONFIG/hypr/config/nvidia.lua"
            ok "NVIDIA environment for Hyprland (~/.config/hypr/config/nvidia.lua)"
        fi
    fi
    # Kernel mode setting, which Wayland needs. Recent nvidia-utils sets it itself.
    if ((DRY_RUN)); then
        run "make sure nvidia_drm modeset=1 is set (/etc/modprobe.d/nvidia-dotfiles.conf if missing)"
    elif grep -rqsE 'nvidia[-_]drm[^#]*modeset=1' /usr/lib/modprobe.d /etc/modprobe.d /proc/cmdline; then
        ok "nvidia_drm modeset=1 already set"
    else
        printf 'options nvidia_drm modeset=1 fbdev=1\n' | sudo tee /etc/modprobe.d/nvidia-dotfiles.conf >/dev/null
        ok "nvidia_drm modeset=1 set in /etc/modprobe.d/nvidia-dotfiles.conf"
    fi
    nvidia_drop_kms_hook
}

# nvidia_drop_kms_hook: with NVIDIA as the only GPU, take mkinitcpio's kms
# hook out (Arch wiki, NVIDIA): it puts nouveau into the initramfs, where it
# can grab the card before the NVIDIA driver. With an integrated GPU too the
# hook stays, for that GPU's early display.
nvidia_drop_kms_hook() {
    ((GPU_AMD || GPU_INTEL)) && return 0
    [[ " $MKINIT_HOOKS " == *" kms "* ]] || return 0
    command -v mkinitcpio >/dev/null || ((DRY_RUN)) || return 0
    local f
    f=$(grep -lsE '^[[:space:]]*HOOKS=' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/*.conf | tail -n 1 || true)
    [[ -n $f ]] || return 0
    backup_system "$f"
    run sudo sed -i -E '/^[[:space:]]*HOOKS=/ s/([( ])kms( |\))/\1\2/; /^[[:space:]]*HOOKS=/ s/  +/ /g; /^[[:space:]]*HOOKS=/ s/\( /(/' "$f"
    if run sudo mkinitcpio -P; then
        ok "kms hook removed from $f, initramfs rebuilt (old file: $f.dotfiles.bak)"
    else
        warn "mkinitcpio -P failed after removing the kms hook. Old file: $f.dotfiles.bak"
    fi
    MKINIT_HOOKS=$(mkinit_hooks)
}

setup_vm_guest() {
    step "Virtual machine guest tools ($VIRT)"
    ok "Installed: $(vm_packages | paste -sd' ' -)"
    case $VIRT in
        kvm|qemu) info "qemu-guest-agent and spice-vdagent start automatically when the VM provides their channel." ;;
    esac
}


# greetd + noctalia-greeter. config.toml follows the format the greeter's own
# print_greetd_config.sh prints; an existing [initial_session] (autologin) is
# carried over. Then the greeter's system setup: PAM session line, state
# folder, appearance file.
setup_greetd() {
    step "Configuring greetd (Noctalia greeter)"
    local conf=/etc/greetd/config.toml setup=/usr/share/noctalia-greeter/setup_greeter_system.sh tmp out
    if ((DRY_RUN)); then
        run "write $conf (noctalia-greeter-session on VT 1, user greeter; an existing [initial_session] is kept)"
        run "install the switch-user login screen (greetd-switch-user.service, /etc/greetd/switch-user.toml, polkit rule)"
        run "sudo $setup"
        return 0
    fi
    backup_system "$conf"
    tmp=$(mktemp)
    cat "$DOTFILES/system/greetd/config.toml" > "$tmp"
    if [[ -f $conf ]]; then
        # shellcheck disable=SC2024  # the redirect writes our own temp file
        sudo awk '/^[[:space:]]*\[/ {keep = /^[[:space:]]*\[initial_session\]/} keep' "$conf" > "$tmp.init" || true
        if [[ -s $tmp.init ]]; then printf '\n' >> "$tmp"; cat "$tmp.init" >> "$tmp"; fi
        rm -f "$tmp.init"
    fi
    sudo install -Dm644 -o root -g root "$tmp" "$conf"
    rm -f "$tmp"
    ok "$conf: noctalia-greeter on VT 1$([[ -e $conf.dotfiles.bak ]] && echo " (old file: $conf.dotfiles.bak)")"
    setup_greetd_switch_user
    if [[ ! -x $setup ]]; then
        warn "$setup not found (is noctalia-greeter installed?). Run it later: sudo $setup"
        return 0
    fi
    backup_system /etc/pam.d/greetd
    if out=$(sudo "$setup" 2>&1); then
        grep -E '^(info|warn):' <<< "$out" | sed 's/^/    /' || true
        ok "Greeter system setup done"
    else
        tail -n 5 <<< "$out" | sed 's/^/    /'
        warn "The greeter's system setup failed. Retry: sudo $setup"
    fi
}

# Second greetd on the next free VT, started on demand by Noctalia's
# switch-user button, so another user can log in beside a running session.
setup_greetd_switch_user() {
    local f dest
    for f in greetd/switch-user.toml systemd/greetd-switch-user.service polkit/50-greetd-switch-user.rules; do
        case $f in
            greetd/*)  dest=/etc/greetd/${f#*/} ;;
            systemd/*) dest=/etc/systemd/system/${f#*/} ;;
            polkit/*)  dest=/etc/polkit-1/rules.d/${f#*/} ;;
        esac
        backup_system "$dest"
        [[ -e $dest ]] || SYS_BACKUPS+=("$dest|(new file: delete it to undo)")
        install_file "$DOTFILES/system/$f" "$dest"
    done
    sudo systemctl daemon-reload || true
    ok "Switch-user login screen: greetd-switch-user.service (started from the Noctalia bar, not at boot)"
}

setup_sddm() {
    step "Configuring SDDM"
    if [[ $ANS_SDDM_THEME == 1 ]]; then
        backup_system /etc/sddm.conf.d/10-theme.conf
        install_file "$DOTFILES/system/sddm.conf.d/10-theme.conf" /etc/sddm.conf.d/10-theme.conf
        ok "Theme: breeze, cursor: breeze_cursors"
    else
        ok "SDDM theme left as it is"
    fi

    # Pre-select the Hyprland session and this user on the first boot
    if ((DRY_RUN)); then
        run "write /var/lib/sddm/state.conf if missing (Session=hyprland, User=$TARGET_USER)"
    elif ! sudo test -e /var/lib/sddm/state.conf; then
        sudo mkdir -p /var/lib/sddm
        printf '[Last]\nSession=/usr/share/wayland-sessions/hyprland.desktop\nUser=%s\n' "$TARGET_USER" \
            | sudo tee /var/lib/sddm/state.conf >/dev/null
        sudo chown sddm:sddm /var/lib/sddm/state.conf 2>/dev/null || true
        ok "Hyprland pre-selected at the login screen"
    fi
}

# pick_user_for PURPOSE: the target user or another login user, chosen by number
pick_user_for() {
    local users=() i
    mapfile -t users < <({ echo "$TARGET_USER"; login_users | grep -vx "$TARGET_USER"; })
    echo "  User to $1:"
    for i in "${!users[@]}"; do printf '    %d) %s\n' $((i + 1)) "${users[i]}"; done
    while true; do
        read_choice "  User [1-${#users[@]}]: " '^[0-9]+$'
        ((ANSWER >= 1 && ANSWER <= ${#users[@]})) && break
        echo "  Pick a number from the list." >&2
    done
    ANSWER=${users[ANSWER-1]}
}

# autologin_target: who logs in at boot after the install: greetd or sddm,
# console (no login manager), or other (a login manager we don't configure).
autologin_target() {
    local dm
    dm=$(chosen_dm)
    if [[ -n $dm ]] && [[ -z $EXISTING_DM || $EXISTING_DM == "$dm" || $ANS_DM_REPLACE != 0 ]]; then echo "$dm"
    elif [[ $EXISTING_DM == sddm || $EXISTING_DM == greetd ]]; then echo "$EXISTING_DM"
    elif [[ -n $EXISTING_DM ]]; then echo other
    else echo console
    fi
}
# autologin_existing: file with autologin already set for that target (or empty)
autologin_existing() {
    case $(autologin_target) in
        greetd) echo "$AUTOLOGIN_GREETD" ;; sddm) echo "$AUTOLOGIN_SDDM" ;; console) echo "$AUTOLOGIN_GETTY" ;;
    esac
}
# autologin_mode: the target, or skip (autologin already set, or another
# login manager is in charge)
autologin_mode() {
    local t
    t=$(autologin_target)
    if [[ $t == other || -n $(autologin_existing) ]]; then echo skip; else echo "$t"; fi
}
autologin_label() {
    case $(autologin_mode) in greetd) echo greetd ;; sddm) echo SDDM ;; *) echo "tty1 console" ;; esac
}

# session_exec FILE USER: the greetd command for a wayland session: its
# Exec= line without field codes, started through USER's login shell (so
# ~/.config/zsh/.zprofile or ~/.bash_profile sets the session environment, as
# with SDDM), escaped for a TOML string
session_exec() {
    local f=/usr/share/wayland-sessions/$1 cmd="" sh
    [[ -f $f ]] && cmd=$(sed -n 's/^Exec=//p' "$f" | head -n 1)
    cmd=${cmd//%[a-zA-Z]/}
    cmd=${cmd%"${cmd##*[![:space:]]}"}
    [[ -n $cmd ]] || cmd=Hyprland
    # The login shell after this install (zsh when you agreed to switch).
    if [[ $2 == "$TARGET_USER" && $ANS_CHSH == 1 ]]; then sh=/usr/bin/zsh
    else sh=$(getent passwd "$2" | cut -d: -f7); fi
    case $sh in
        */zsh|*/bash) [[ $cmd == *"'"* ]] || cmd="$sh -l -c 'exec $cmd'" ;;
    esac
    cmd=${cmd//\\/\\\\}
    printf '%s' "${cmd//\"/\\\"}"
}

setup_autologin() {
    case $AUTOLOGIN_MODE in
        skip|"") return 0 ;;
        console)
            step "Configuring console autologin (tty1)"
            local conf=/etc/systemd/system/getty@tty1.service.d/autologin.conf
            if ((DRY_RUN)); then
                run "write $conf (agetty --autologin $AUTOLOGIN_USER)"
            else
                sudo mkdir -p "${conf%/*}"
                sed "s/@USER@/$AUTOLOGIN_USER/" "$DOTFILES/system/getty-autologin.conf.template" \
                    | sudo tee "$conf" >/dev/null
            fi
            ok "Console autologin: $AUTOLOGIN_USER on tty1 (undo: sudo rm $conf)" ;;
        greetd)
            step "Configuring greetd autologin"
            local gconf=/etc/greetd/config.toml cmd
            cmd=$(session_exec "$AUTOLOGIN_SESSION" "$AUTOLOGIN_USER")
            info "greetd starts the session once at boot; after logging out the greeter is shown."
            if ((DRY_RUN)); then
                run "add [initial_session] to $gconf (command = \"$cmd\", user = \"$AUTOLOGIN_USER\")"
            elif grep -qsE '^[[:space:]]*\[initial_session\]' "$gconf"; then
                ok "$gconf already has an [initial_session]; left as it is"
                return 0
            else
                backup_system "$gconf"
                printf '\n[initial_session]\ncommand = "%s"\nuser = "%s"\n' "$cmd" "$AUTOLOGIN_USER" \
                    | sudo tee -a "$gconf" >/dev/null
            fi
            ok "Autologin: $AUTOLOGIN_USER into $AUTOLOGIN_SESSION (undo: remove [initial_session] from $gconf)" ;;
        sddm)
            step "Configuring SDDM autologin"
            info "SDDM logs in without a password at boot. Logging out still shows" \
                 "the normal login screen (Relogin=false)."
            if ((DRY_RUN)); then
                run "write /etc/sddm.conf.d/20-autologin.conf (User=$AUTOLOGIN_USER, Session=$AUTOLOGIN_SESSION)"
            else
                sudo mkdir -p /etc/sddm.conf.d
                sed -e "s/@USER@/$AUTOLOGIN_USER/" -e "s/@SESSION@/$AUTOLOGIN_SESSION/" \
                    "$DOTFILES/system/sddm.conf.d/20-autologin.conf.template" \
                    | sudo tee /etc/sddm.conf.d/20-autologin.conf >/dev/null
            fi
            ok "Autologin: $AUTOLOGIN_USER into $AUTOLOGIN_SESSION (undo: sudo rm /etc/sddm.conf.d/20-autologin.conf)" ;;
    esac
}


# ============================================================================
# Questions: everything the install needs to know, asked before it starts
# ============================================================================
# Each answer is empty until asked, so after a change in the summary (m, s)
# only new questions come up; r empties them all.
AUTOLOGIN_MODE="" AUTOLOGIN_USER="" AUTOLOGIN_SESSION="hyprland.desktop"
ANS_GITCONFIG="" ANS_CHSH="" ANS_OLD_ZSHENV="" ANS_GCR="" ANS_PULSE="" ANS_JACK=""
ANS_SDDM_THEME="" ANS_DM_REPLACE="" ANS_EXTRA="" ANS_NSSWITCH="" ANS_CLAUDE="" SSHD_WANTED=""
REFLECTOR="" REFLECTOR_COUNTRIES="" FW_ASKED=0 FW_PORTS="" GIT_ASKED=0

reset_answers() {
    AUTOLOGIN_MODE="" AUTOLOGIN_USER="" AUTOLOGIN_SESSION="hyprland.desktop"
    ANS_GITCONFIG="" ANS_CHSH="" ANS_OLD_ZSHENV="" ANS_GCR="" ANS_PULSE="" ANS_JACK=""
    ANS_SDDM_THEME="" ANS_DM_REPLACE="" ANS_EXTRA="" ANS_NSSWITCH="" ANS_CLAUDE="" SSHD_WANTED=""
    REFLECTOR="" REFLECTOR_COUNTRIES="" FW_ASKED=0 FW_PORTS="" GIT_ASKED=0
    SCRIPTS_DIR_ANS=""
    GIT_NAME="" GIT_EMAIL=""
}

# yn QUESTION: prints 1 or 0
yn() { if ask "$1"; then echo 1; else echo 0; fi; }

ask_extra() {
    ((DO_PACKAGES && ! EXTRA_ENABLED)) || return 0
    [[ -n $ANS_EXTRA ]] && return 0
    ANS_EXTRA=$(yn "The [extra] repository is disabled; most packages come from it. Enable it in /etc/pacman.conf (backup kept)?")
    [[ $ANS_EXTRA == 1 ]] || die "The packages can't be installed without [extra]. Enable it, or run with --no-packages."
}

ask_dm() {
    local dm
    dm=$(chosen_dm)
    [[ -n $dm ]] || return 0
    if [[ -n $EXISTING_DM && $EXISTING_DM != "$dm" && -z $ANS_DM_REPLACE ]]; then
        ANS_DM_REPLACE=$(yn "Replace your login manager ($EXISTING_DM) with ${C_TITLE[$dm]}? (n = install it but keep $EXISTING_DM)")
    fi
    [[ $dm == sddm && -z $ANS_SDDM_THEME ]] || return 0
    if ((SDDM_THEME_BREEZE)); then
        ANS_SDDM_THEME=0
    elif [[ $EXISTING_DM == sddm ]]; then
        ANS_SDDM_THEME=$(yn "SDDM is already your login screen. Switch its theme to Breeze?")
    else
        ANS_SDDM_THEME=1
    fi
}

ask_autologin() {
    selected autologin || return 0
    [[ -n $AUTOLOGIN_MODE ]] && return 0
    local sessions=() s i
    AUTOLOGIN_MODE=$(autologin_mode)
    case $AUTOLOGIN_MODE in
        skip) return 0 ;;
        console)
            echo "Autologin (no login manager): you are logged in on the tty1 text console."
            pick_user_for "log in automatically on tty1" ;;
        greetd|sddm)
            echo "Autologin with $(autologin_label):"
            pick_user_for "log in automatically" ;;
    esac
    AUTOLOGIN_USER=$ANSWER
    [[ $AUTOLOGIN_MODE == console ]] && return 0
    # greetd starts the command directly, so only Wayland sessions fit it.
    for s in /usr/share/wayland-sessions/*.desktop; do [[ -e $s ]] && sessions+=("${s##*/}"); done
    if [[ $AUTOLOGIN_MODE == sddm ]]; then
        for s in /usr/share/xsessions/*.desktop; do [[ -e $s ]] && sessions+=("${s##*/}"); done
    fi
    if ((${#sessions[@]} == 0)); then
        AUTOLOGIN_SESSION=hyprland.desktop
    else
        echo "  Session to start:"
        for i in "${!sessions[@]}"; do printf '    %d) %s\n' $((i + 1)) "${sessions[i]}"; done
        while true; do
            read_choice "  Session [1-${#sessions[@]}]: " '^[0-9]+$'
            ((ANSWER >= 1 && ANSWER <= ${#sessions[@]})) && break
            echo "  Pick a number from the list." >&2
        done
        AUTOLOGIN_SESSION=${sessions[ANSWER-1]}
    fi
}

ask_zsh() {
    selected zsh || return 0
    if [[ -z $ANS_CHSH ]]; then
        if [[ $TARGET_SHELL == */zsh ]]; then ANS_CHSH=0
        else ANS_CHSH=$(yn "Make zsh the login shell of $TARGET_USER? (now: ${TARGET_SHELL:-unknown}; settings in ~/.bashrc etc. stop applying at login)")
        fi
    fi
    if ((OLD_ZSHENV)) && [[ -z $ANS_OLD_ZSHENV ]]; then
        ANS_OLD_ZSHENV=$(yn "An earlier run set ZDOTDIR for every user in /etc/zsh/zshenv. Remove that line (it is now set per user)?")
    fi
}

ask_git() {
    selected cli || return 0
    if ((GITCONFIG_EXISTS)) && [[ -z $ANS_GITCONFIG ]]; then
        if ask "Keep your ~/.gitconfig? Its settings then override the dotfiles' git config (n = move it to the backup)"; then
            ANS_GITCONFIG=keep
        else
            ANS_GITCONFIG=move
        fi
    fi
    ((GIT_ASKED)) && return 0
    GIT_ASKED=1
    local old="$TARGET_HOME/.gitconfig"
    # An existing ~/.config/git/user is kept as it is.
    if uexec test -f "$CONFIG/git/user" 2>/dev/null; then return 0; fi
    if uexec test -f "$old" 2>/dev/null; then
        GIT_NAME=${GIT_NAME:-$(uexec git config --file "$old" user.name || true)}
        GIT_EMAIL=${GIT_EMAIL:-$(uexec git config --file "$old" user.email || true)}
    fi
    [[ -n $GIT_NAME && -n $GIT_EMAIL ]] && return 0
    if ask "Set a git name and email for $TARGET_USER?"; then
        if [[ -z $GIT_NAME ]]; then read_choice "  Git name: " '.'; GIT_NAME=$ANSWER; fi
        if [[ -z $GIT_EMAIL ]]; then read_choice "  Git email: " '^[^[:space:]]+@[^[:space:]]+$'; GIT_EMAIL=$ANSWER; fi
    fi
}

# want_sshd: whether the SSH server runs after the install
want_sshd() { [[ $SSHD_WANTED == 1 ]]; }

ask_ssh() {
    selected ssh-gpg || return 0
    if [[ -z $SSHD_WANTED ]]; then
        if ((SSHD_ACTIVE)); then SSHD_WANTED=1
        elif [[ $PROFILE == server-* ]]; then SSHD_WANTED=1
        else SSHD_WANTED=$(yn "Enable the SSH server (sshd) so this machine accepts SSH logins?")
        fi
    fi
    if [[ -z $ANS_GCR ]]; then
        if ((GCR_ENABLED)); then
            ANS_GCR=1
        elif [[ -n $OTHER_SSH_AGENT ]]; then
            ANS_GCR=$(yn "You already use an SSH agent ($OTHER_SSH_AGENT). Switch to gcr-ssh-agent (keys unlocked through the keyring)?")
        else
            ANS_GCR=1
        fi
    fi
}

ask_audio() {
    selected hyprland || return 0
    if ((HAS_PULSEAUDIO)) && [[ -z $ANS_PULSE ]]; then
        ANS_PULSE=$(yn "PulseAudio is installed. Replace it with PipeWire (pipewire-pulse)? (n = keep PulseAudio; the volume keys then won't work in Hyprland)")
    fi
    if ((HAS_JACK2)) && [[ -z $ANS_JACK ]]; then
        ANS_JACK=$(yn "JACK2 is installed. Replace it with PipeWire's JACK support (pipewire-jack)?")
    fi
}

# Ports always allowed through the firewall, one per line: "port/proto (why)"
fw_always() {
    local p
    if ((SSHD_ACTIVE || IN_SSH)) || want_sshd; then
        for p in $SSH_PORTS; do echo "$p/tcp (SSH)"; done
    fi
    if selected printing; then echo "5353/udp (mDNS: network printer discovery)"; fi
    return 0
}

declare -A FW_SEL=()
fw_label() { local e=${OPEN_PORTS[$1]}; L_SECTION="" L_TITLE=${e%%|*} L_SHORT=${e#*|}; }
fw_on()    { [[ -n ${FW_SEL[$1]:-} ]]; }
fw_set()   { if (($2)); then FW_SEL[$1]=1; else unset "FW_SEL[$1]"; fi; }

ask_firewall() {
    selected firewall || return 0
    ((FW_ASKED)) && return 0
    FW_ASKED=1 FW_PORTS=""
    [[ -n $OTHER_FIREWALL ]] && return 0
    ((UFW_ACTIVE)) && return 0
    local i e always
    always=$(fw_always)
    echo
    echo "Firewall: incoming connections will be blocked$( [[ -n $always ]] && echo ", except:")"
    local line
    while IFS= read -r line; do [[ -n $line ]] && echo "    $line"; done <<< "$always"
    if ((${#OPEN_PORTS[@]} == 0)); then
        echo "  Nothing else on this machine accepts connections from the network right now."
        if ask "  Allow any other incoming ports?"; then ask_typed_ports; fi
        return 0
    fi
    echo "  These ports accept connections from the network right now:"
    for e in "${OPEN_PORTS[@]}"; do printf '    %-12s %s\n' "${e%%|*}" "${e#*|}"; done
    echo "  1) Allow all of these   2) Choose which to allow   3) Block all of these   4) Type the ports to allow"
    read_choice "  Firewall [1-4]: " '^[1-4]$'
    case $ANSWER in
        1) for e in "${OPEN_PORTS[@]}"; do FW_PORTS+="${FW_PORTS:+ }${e%%|*}"; done ;;
        2)
            FW_SEL=()
            mapfile -t CL_ITEMS < <(seq 0 $((${#OPEN_PORTS[@]} - 1)))
            CL_LABEL=fw_label CL_ON=fw_on CL_SET=fw_set CL_INFO=""
            run_checklist "Ports to allow"
            for i in "${!FW_SEL[@]}"; do e=${OPEN_PORTS[$i]}; FW_PORTS+="${FW_PORTS:+ }${e%%|*}"; done ;;
        3) ;;
        4) ask_typed_ports ;;
    esac
}

ask_typed_ports() {
    read_choice "  Ports to allow, e.g. 8080/tcp 51820/udp 1714:1764/tcp (or none): " \
        '^(none|[0-9]{1,5}(:[0-9]{1,5})?(/(tcp|udp))?([ ,]+[0-9]{1,5}(:[0-9]{1,5})?(/(tcp|udp))?)*)$'
    [[ $ANSWER == none ]] || FW_PORTS+="${FW_PORTS:+ }${ANSWER//,/ }"
}

ask_reflector() {
    selected maintenance || return 0
    [[ -n $REFLECTOR ]] && return 0
    if [[ -n $REFLECTOR_STATE ]]; then REFLECTOR=keep; return 0; fi
    REFLECTOR=$(yn "Let reflector rewrite /etc/pacman.d/mirrorlist weekly with the fastest mirrors? (the current list is backed up)")
    if [[ $REFLECTOR == 1 ]]; then
        read_choice "  Mirror countries, comma-separated (e.g. Germany,France): " '^[A-Za-z][A-Za-z ,.-]*$'
        REFLECTOR_COUNTRIES=$ANSWER
    fi
}

NSSWITCH_NEW=""
ask_printing() {
    selected printing || return 0
    [[ -n $ANS_NSSWITCH ]] && return 0
    if grep -q 'mdns_minimal' /etc/nsswitch.conf; then ANS_NSSWITCH=already; return 0; fi
    # Before resolve (systemd-resolved), or before dns where resolve isn't used.
    NSSWITCH_NEW=$(sed -E '/^hosts:/{/\<resolve\>/{s/\<resolve\>/mdns_minimal [NOTFOUND=return] resolve/;b};s/\<dns\>/mdns_minimal [NOTFOUND=return] dns/}' /etc/nsswitch.conf)
    if [[ $NSSWITCH_NEW == "$(</etc/nsswitch.conf)" ]]; then
        echo "Network printers are found through *.local names, but the hosts: line in /etc/nsswitch.conf has neither resolve nor dns. Add mdns_minimal [NOTFOUND=return] there by hand."
        ANS_NSSWITCH=nochange; return 0
    fi
    echo "Network printers are found through *.local names. Proposed change to /etc/nsswitch.conf:"
    diff <(cat /etc/nsswitch.conf) <(echo "$NSSWITCH_NEW") | sed 's/^/    /' || true
    ANS_NSSWITCH=$(yn "  Apply it?")
}

ask_claude() {
    selected apps && app_chosen claude || return 0
    [[ -n $ANS_CLAUDE ]] && return 0
    if claude_installed; then ANS_CLAUDE=installed; return 0; fi
    ANS_CLAUDE=$(yn "Download Anthropic's Claude Code installer (https://claude.ai/install.sh) and run it as $TARGET_USER?")
}

collect_answers() {
    ask_extra
    ask_dm
    ask_autologin
    ask_scripts
    ask_zsh
    ask_git
    ask_ssh
    ask_audio
    ask_firewall
    ask_reflector
    ask_printing
    ask_claude
    return 0
}

yesno() { case $1 in 1) echo yes ;; 0) echo no ;; *) echo "$1" ;; esac; }

answers_summary() {
    [[ -n $ANS_EXTRA ]] && echo "Enable the [extra] repository: $(yesno "$ANS_EXTRA")"
    local dm
    dm=$(chosen_dm)
    [[ -n $dm && -n $ANS_DM_REPLACE ]] && echo "${C_TITLE[$dm]} replaces $EXISTING_DM: $(yesno "$ANS_DM_REPLACE")"
    selected sddm && echo "SDDM Breeze theme: $(yesno "$ANS_SDDM_THEME")"
    if selected autologin; then
        case $AUTOLOGIN_MODE in
            skip)    local al; al=$(autologin_existing)
                     echo "Autologin: not set up (${al:+already set in $al}${al:-$EXISTING_DM is in charge})" ;;
            console) echo "Autologin: $AUTOLOGIN_USER on the tty1 console" ;;
            sddm|greetd) echo "Autologin: $AUTOLOGIN_USER into $AUTOLOGIN_SESSION ($(autologin_label))" ;;
        esac
    fi
    if selected zsh; then
        if [[ $TARGET_SHELL == */zsh ]]; then echo "zsh as login shell: already"; else echo "zsh as login shell: $(yesno "$ANS_CHSH")"; fi
        [[ -n $ANS_OLD_ZSHENV ]] && echo "Remove the old ZDOTDIR line from /etc/zsh/zshenv: $(yesno "$ANS_OLD_ZSHENV")"
    fi
    if selected cli; then
        [[ -n $ANS_GITCONFIG ]] && echo "~/.gitconfig: $ANS_GITCONFIG"
        echo "Git identity: $( [[ -n $GIT_NAME && -n $GIT_EMAIL ]] && echo "$GIT_NAME <$GIT_EMAIL>" || echo "kept / not set")"
    fi
    if selected ssh-gpg; then
        if ((SSHD_ACTIVE)); then echo "SSH server (sshd): already enabled"; else echo "SSH server (sshd): $(yesno "$SSHD_WANTED")"; fi
        echo "SSH agent: $( [[ $ANS_GCR == 1 ]] && echo "gcr-ssh-agent" || echo "keep $OTHER_SSH_AGENT")"
    fi
    [[ -n $ANS_PULSE ]] && echo "Replace PulseAudio with PipeWire: $(yesno "$ANS_PULSE")"
    [[ -n $ANS_JACK ]] && echo "Replace JACK2 with pipewire-jack: $(yesno "$ANS_JACK")"
    if selected firewall && ((UFW_ACTIVE)); then
        echo "Firewall: ufw already active, rules kept"
    elif selected firewall && [[ -z $OTHER_FIREWALL ]]; then
        local always
        always=$(fw_always | cut -d' ' -f1 | paste -sd' ' - || true)
        echo "Firewall allows: ${always:+$always }${FW_PORTS:-}$( [[ -z $always$FW_PORTS ]] && echo "nothing incoming")"
    fi
    if selected maintenance; then
        case $REFLECTOR in
            1) echo "Mirror list: reflector, weekly ($REFLECTOR_COUNTRIES)" ;;
            0) echo "Mirror list: left as it is (reflector not enabled)" ;;
        esac
    fi
    [[ $ANS_NSSWITCH == 0 || $ANS_NSSWITCH == 1 ]] && echo "nsswitch.conf change for printers: $(yesno "$ANS_NSSWITCH")"
    [[ $ANS_CLAUDE == 0 || $ANS_CLAUDE == 1 ]] && echo "Run the Claude Code installer: $(yesno "$ANS_CLAUDE")"
    if greetd_autologin; then
        local why
        why=$(fde_pam_reason)
        echo "Unlock the keyring with the LUKS password at autologin (pam_fde_boot_pw, AUR): ${why:+no, }${why:-yes}"
    fi
    return 0
}


# --- Fingerprint ------------------------------------------------------------
setup_fingerprint() {
    step "Fingerprint reader"
    ok "fprintd installed"
    info "Enroll a finger yourself (touch the sensor until it says enroll-completed):" \
         "  fprintd-enroll -f right-index-finger      then test it with: fprintd-verify" \
         "If it says 'Not Authorized', run it with sudo:  sudo fprintd-enroll -f right-index-finger $TARGET_USER"
}

# pam_insert FILE NOTE ANCHOR LINE...: put LINEs (preceded by "# NOTE")
# before the first auth line matching the regex ANCHOR (empty: any auth line). Keeps FILE.dotfiles.bak, does nothing if
# the file already uses pam_fprintd. Sets PAM_CHANGED=1 when it edited FILE.
PAM_CHANGED=0
pam_insert() {
    local file=$1 note=$2 anchor=${3:-}; shift 3
    PAM_CHANGED=0
    if [[ ! -f $file ]]; then
        if ((DRY_RUN)); then run "insert into $file: $*"; return 0; fi
        warn "$file does not exist."; return 1
    fi
    if grep -qE '^[^#]*pam_fprintd\.so' "$file"; then ok "$file already uses pam_fprintd"; return 0; fi
    if ((DRY_RUN)); then run "insert into $file: $*"; PAM_CHANGED=1; return 0; fi
    [[ -f /usr/lib/security/pam_fprintd.so ]] || { warn "pam_fprintd.so not found (is fprintd installed?)."; return 1; }

    backup_system "$file"
    local tmp
    tmp=$(mktemp)
    PAM_NOTE=$note PAM_ANCHOR=$anchor PAM_LINES=$(printf '%s\n' "$@") awk '
        BEGIN { n = split(ENVIRON["PAM_LINES"], L, "\n") }
        !done && /^[[:space:]]*-?auth[[:space:]]/ && $0 ~ ENVIRON["PAM_ANCHOR"] {
            print "# " ENVIRON["PAM_NOTE"]
            for (i = 1; i <= n; i++) if (L[i] != "") print L[i]
            done = 1
        }
        { print }' "$file" > "$tmp"
    if ! grep -qF "# $note" "$tmp"; then rm -f "$tmp"; warn "No matching auth line in $file; left unchanged."; return 1; fi
    sudo install -m644 -o root -g root "$tmp" "$file"
    rm -f "$tmp"
    PAM_CHANGED=1
}

setup_fp_sudo() {
    step "Fingerprint for sudo"
    if pam_insert /etc/pam.d/sudo "dotfiles install.sh: fingerprint first, password as fallback" "" \
        "auth            sufficient      pam_fprintd.so" && ((PAM_CHANGED)); then
        ok "sudo accepts an enrolled fingerprint, password as fallback (until you enroll one: password only)"
        info "Undo: sudo cp /etc/pam.d/sudo.dotfiles.bak /etc/pam.d/sudo"
    fi
}

setup_fp_sddm() {
    step "Fingerprint at the SDDM login screen"
    if pam_insert /etc/pam.d/sddm "dotfiles install.sh: password first; empty password + Enter, then scan a finger" "" \
        "auth        [success=1 new_authtok_reqd=1 default=ignore]  pam_unix.so try_first_pass likeauth nullok" \
        "auth        sufficient  pam_fprintd.so"; then
        if ((PAM_CHANGED)); then
            ok "SDDM: type your password, or press Enter on an empty field and scan an enrolled finger"
            info "A fingerprint login leaves the keyring locked: apps ask for its password once." \
                 "Undo: sudo cp /etc/pam.d/sddm.dotfiles.bak /etc/pam.d/sddm"
        fi
    fi
}

# Same password-first rule for greetd, placed after its securetty/nologin
# checks (just before the system-local-login include).
setup_fp_greetd() {
    step "Fingerprint at the greetd login screen"
    if pam_insert /etc/pam.d/greetd "dotfiles install.sh: password first; empty password + Enter, then scan a finger" \
        'include[[:space:]]+system-local-login' \
        "auth       [success=1 new_authtok_reqd=1 default=ignore]  pam_unix.so try_first_pass likeauth nullok" \
        "auth       sufficient   pam_fprintd.so"; then
        if ((PAM_CHANGED)); then
            ok "greetd: type your password, or submit an empty one and scan an enrolled finger"
            info "A fingerprint login leaves the keyring locked: apps ask for its password once." \
                 "Undo: sudo cp /etc/pam.d/greetd.dotfiles.bak /etc/pam.d/greetd"
        fi
    fi
}


setup_zsh() {
    step "Setting up zsh"
    # ZDOTDIR per user (~/.zshenv), so other users' zsh setups are untouched.
    if uexec grep -qs 'ZDOTDIR=' "$TARGET_HOME/.zshenv"; then
        ok "~/.zshenv already sets ZDOTDIR"
    else
        # Appending keeps whatever ~/.zshenv already contains.
        if ((DRY_RUN)); then
            run "append home/.zshenv to $TARGET_HOME/.zshenv"
        else
            # shellcheck disable=SC2016  # $1/$2 expand in the inner shell
            uexec bash -c 'cat "$1" >> "$2"' _ "$SRC/home/.zshenv" "$TARGET_HOME/.zshenv"
        fi
        ok "ZDOTDIR=~/.config/zsh set in ~/.zshenv"
    fi
    if [[ $ANS_OLD_ZSHENV == 1 ]]; then
        backup_system /etc/zsh/zshenv
        run sudo sed -i '/^# Appended to \/etc\/zsh\/zshenv by install.sh/,/^export ZDOTDIR=/d' /etc/zsh/zshenv
        ok "Removed the old ZDOTDIR line from /etc/zsh/zshenv"
    fi
    if [[ $ANS_CHSH == 1 ]]; then
        run sudo chsh -s /usr/bin/zsh "$TARGET_USER"
        ok "Login shell changed to zsh"
    else
        ok "Login shell left as ${TARGET_SHELL:-it is}"
    fi
}

setup_cli() {
    step "Setting up git"
    if [[ $ANS_GITCONFIG == move ]]; then
        backup_path "$TARGET_HOME/.gitconfig"
    elif ((GITCONFIG_EXISTS)); then
        ok "~/.gitconfig kept (its settings override ~/.config/git/config)"
    fi
    local user_file="$CONFIG/git/user"
    if uexec test -f "$BACKUP_DIR/.config/git/user" 2>/dev/null; then
        urun install -m644 "$BACKUP_DIR/.config/git/user" "$user_file"
        ok "Kept your previous git identity"
        return 0
    fi
    if [[ -z $GIT_NAME || -z $GIT_EMAIL ]]; then
        warn "No git identity set. Later run: git config --file ~/.config/git/user user.name 'Name'  (and user.email)"
        return 0
    fi
    urun git config --file "$user_file" user.name "$GIT_NAME"
    urun git config --file "$user_file" user.email "$GIT_EMAIL"
    ok "Git identity saved to $user_file"
}


setup_nvim_ide() {
    backup_path "$CONFIG/.luacheckrc"
    urun install -Dm644 "$SRC/.luacheckrc" "$CONFIG/.luacheckrc"
    if ! command -v nvim >/dev/null && ((! DRY_RUN)); then
        warn "nvim not installed, skipping plugin setup"; return 0
    fi

    step "Downloading Neovim spell files (en)"
    local spell="$TARGET_HOME/.local/share/nvim/site/spell" f
    urun mkdir -p "$spell"
    for f in en.utf-8.spl en.utf-8.sug; do
        if uexec test -s "$spell/$f" 2>/dev/null; then
            ok "$f already present"
        elif urun curl -fsSLo "$spell/$f" "https://ftp.nluug.nl/pub/vim/runtime/spell/$f"; then
            ok "$f"
        else
            warn "Could not download $f. Neovim will offer to fetch it on first launch."
        fi
    done

    # Compile the personal word list (the .spl file is not in the repository).
    if uexec test -f "$CONFIG/nvim/spell/en.utf-8.add" 2>/dev/null || ((DRY_RUN)); then
        urun nvim --headless "+mkspell! $CONFIG/nvim/spell/en.utf-8.add" +qa \
            || warn "Could not compile the spell word list (run :mkspell! in nvim)."
    fi

    step "Installing Neovim plugins (pinned by lazy-lock.json)"
    if urun nvim --headless "+Lazy! restore" +qa; then ok "plugins"; else warn "lazy.nvim reported errors. Run :Lazy in nvim."; fi

    step "Compiling tree-sitter parsers"
    if urun nvim --headless "+lua require('nvim-treesitter').install(vim.g.treesitter_parsers):wait(600000)" +qa; then
        ok "parsers"
    else
        warn "Parser install failed. Run :TSUpdate in nvim."
    fi
}

setup_yazi() {
    step "Installing yazi plugins (package.toml)"
    if ((DRY_RUN)); then run "cd $CONFIG/yazi && ya pkg install"; return 0; fi
    if ! command -v ya >/dev/null; then warn "yazi not installed, skipping plugins"; return 0; fi
    # shellcheck disable=SC2016  # $1 expands in the inner shell
    if uexec bash -c 'cd "$1" && ya pkg install' _ "$CONFIG/yazi"; then ok "yazi plugins"; else warn "'ya pkg install' failed. The bundled yafg copy still works."; fi
}

setup_kde() {
    if ((PLASMA)); then
        step "KDE service cache"
        ok "Left to Plasma (it keeps the cache up to date)"
        return 0
    fi
    step "Building the KDE service cache (Dolphin 'Open with')"
    if command -v kbuildsycoca6 >/dev/null; then
        if urun env XDG_MENU_PREFIX=arch- kbuildsycoca6 --noincremental >/dev/null 2>&1; then ok "done"; else warn "kbuildsycoca6 failed. It runs again after login."; fi
    fi
}

setup_printing() {
    step "Network printer discovery"
    case $ANS_NSSWITCH in
        already) ok "nsswitch.conf already resolves .local names" ;;
        nochange) warn "nsswitch.conf not changed: add mdns_minimal [NOTFOUND=return] to its hosts: line by hand" ;;
        1)
            backup_system /etc/nsswitch.conf
            if ((DRY_RUN)); then
                run "write new /etc/nsswitch.conf"
            else
                echo "$NSSWITCH_NEW" | sudo tee /etc/nsswitch.conf >/dev/null
            fi
            ok "nsswitch.conf updated (old file: /etc/nsswitch.conf.dotfiles.bak)" ;;
        *) ok "nsswitch.conf left as it is (network printers may not be found by name)" ;;
    esac
}

setup_firewall() {
    step "Firewall"
    if [[ -n $OTHER_FIREWALL ]]; then ok "Left to $OTHER_FIREWALL"; return 0; fi
    if ((UFW_ACTIVE)); then ok "ufw is already active; its rules are kept"; return 0; fi
    if ! command -v ufw >/dev/null && ((! DRY_RUN)); then warn "ufw not installed"; return 0; fi
    local p
    run sudo ufw default deny incoming
    run sudo ufw default allow outgoing
    while IFS= read -r p; do
        [[ -n $p ]] || continue
        run sudo ufw allow "${p%% *}"
        ok "Allowed ${p}"
    done <<< "$(fw_always)"
    for p in $FW_PORTS; do
        run sudo ufw allow "$p"
        ok "Allowed $p"
    done
    if ((IN_CHROOT)); then
        run sudo sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
        ok "ufw enabled for the next boot (chroot: not started now)"
    elif run sudo ufw --force enable; then
        ok "ufw firewall on (deny incoming, allow outgoing)"
    else
        # Usually a kernel upgrade still waiting for a reboot. Mark ufw as
        # enabled so ufw.service applies the rules at the next boot.
        run sudo sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
        warn "ufw could not start now (reboot pending?). It will start at boot."
    fi
}

setup_maintenance() {
    step "Maintenance settings"
    case $REFLECTOR in
        keep) ok "reflector settings kept" ;;
        1)
            backup_system /etc/pacman.d/mirrorlist
            backup_system /etc/xdg/reflector/reflector.conf
            if ((DRY_RUN)); then
                run "write /etc/xdg/reflector/reflector.conf (--country $REFLECTOR_COUNTRIES)"
            else
                sudo mkdir -p /etc/xdg/reflector
                # reflector shell-splits each line: quote names with spaces.
                sed "s/^--country .*/--country '$REFLECTOR_COUNTRIES'/" "$DOTFILES/system/reflector/reflector.conf" \
                    | sudo tee /etc/xdg/reflector/reflector.conf >/dev/null
            fi
            ok "reflector: weekly mirror refresh for $REFLECTOR_COUNTRIES" ;;
        *) ok "Mirror list left as it is" ;;
    esac
}

setup_hardware() {
    step "Hardware settings"
    if ((ZRAM_EXISTS)); then
        ok "zram swap already set up, left as it is"
    else
        install_file "$DOTFILES/system/systemd/zram-generator.conf" /etc/systemd/zram-generator.conf
        SYS_BACKUPS+=("/etc/systemd/zram-generator.conf|(new file: delete it to undo)")
        ok "zram swap (active after reboot)"
    fi
    [[ -n $VIRT ]] && ok "CPU microcode skipped (virtual machine)"
    return 0
}

setup_ssh_gpg() {
    step "Setting up SSH and GPG folders"
    # SSH: private folder, config template only if there is no config yet
    urun install -dm700 "$TARGET_HOME/.ssh"
    if uexec test -e "$TARGET_HOME/.ssh/config" 2>/dev/null; then
        # shellcheck disable=SC2088  # display text, not a path
        ok "~/.ssh/config exists, left unchanged (template: home/.ssh/config)"
    else
        urun install -m600 "$SRC/home/.ssh/config" "$TARGET_HOME/.ssh/config"
        # shellcheck disable=SC2088
        ok "~/.ssh/config installed"
    fi

    if ((GPG_LEGACY)); then
        # shellcheck disable=SC2088
        ok "GPG: ~/.gnupg stays in use, its config left unchanged"
    else
        # GPG: GNUPGHOME must exist and be private (gpg refuses group/other access)
        urun install -dm700 "$GNUPGHOME_DIR"
        local f
        for f in gpg-agent.conf gpg.conf; do
            backup_path "$GNUPGHOME_DIR/$f"
            urun install -m600 "$SRC/home/.local/share/gnupg/$f" "$GNUPGHOME_DIR/$f"
        done
        if selected hyprland; then
            ok "GNUPGHOME=$GNUPGHOME_DIR (pinentry-qt)"
        else
            # No desktop: ask for passphrases in the terminal instead of a Qt dialog
            urun sed -i 's#/usr/bin/pinentry-qt#/usr/bin/pinentry-curses#' "$GNUPGHOME_DIR/gpg-agent.conf"
            ok "GNUPGHOME=$GNUPGHOME_DIR (pinentry-curses: no desktop selected)"
        fi
    fi

    if want_sshd && ((! SSHD_ACTIVE)); then
        if run sudo systemctl enable sshd.service; then ok "SSH server (sshd) enabled"; else warn "Could not enable sshd"; fi
    fi
    [[ $ANS_GCR == 1 ]] || ok "SSH agent: keeping $OTHER_SSH_AGENT"
}

setup_apps() {
    step "Extra apps"
    local i names=()
    for i in "${!APP_NAME[@]}"; do app_on "$i" && names+=("${APP_NAME[i]}"); done
    ok "Installed: ${names[*]:-none}"
    app_chosen tailscale && info "Tailscale is installed but not enabled. To use it: sudo systemctl enable --now tailscaled; sudo tailscale up"
    app_chosen claude && setup_claude
    return 0
}

# setup_claude: download the installer to a file first (HTTPS only, nothing
# runs if the download fails), then run it as the target user. When that is
# you, the sudo login is dropped while it runs.
setup_claude() {
    step "Claude Code"
    local url=https://claude.ai/install.sh tmp head2=""
    case $ANS_CLAUDE in
        installed) ok "Claude Code already installed" ;;
        1)
            if ((DRY_RUN)); then run "download $url, then run it as $TARGET_USER"; return 0; fi
            tmp=$(uexec mktemp)
            if ! urun curl -fsSL --proto '=https' --tlsv1.2 -o "$tmp" "$url"; then
                urun rm -f "$tmp"; warn "Could not download the Claude Code installer. Install it later: $url"; return 0
            fi
            IFS= read -r -n2 head2 < <(uexec cat "$tmp") || true
            if [[ $head2 != '#!' ]]; then
                urun rm -f "$tmp"; warn "The download from $url is not a script; not run."; return 0
            fi
            ((OTHER)) || sudo_drop
            if uexec bash "$tmp"; then
                ok "Claude Code installed in ~/.local/bin (sign in by running: claude)"
            else
                warn "The Claude Code installer failed. See https://docs.claude.com/en/docs/claude-code/setup"
            fi
            ((OTHER)) || sudo_resume
            urun rm -f "$tmp" ;;
        *) ok "Claude Code installer not run (install it later: curl -fsSL $url | bash)" ;;
    esac
}


# --- Keyring unlock at greetd autologin (pam_fde_boot_pw) ------------------
# With autologin nobody types a password, so gnome-keyring stays locked.
# pam_fde_boot_pw hands the password typed at the LUKS prompt at boot to
# pam_gnome_keyring, which unlocks the keyring with it. That needs: greetd
# autologin, an encrypted root unlocked by systemd in the initramfs
# (sd-encrypt hook, which keeps the password in the kernel keyring), and
# gnome-keyring (not KWallet).

# greetd_autologin: greetd logs a user in at boot after this install
greetd_autologin() {
    [[ $(autologin_target) == greetd ]] || return 1
    { selected autologin && [[ $AUTOLOGIN_MODE == greetd ]]; } || [[ -n $AUTOLOGIN_GREETD ]]
}
# fde_pam_reason: why pam_fde_boot_pw is left out (empty: it is set up)
fde_pam_reason() {
    if ((! ROOT_ENCRYPTED)); then echo "root partition not encrypted"
    elif [[ " $MKINIT_HOOKS " != *" sd-encrypt "* ]]; then echo "needs the sd-encrypt hook in mkinitcpio (udev 'encrypt' hook found or none)"
    elif ((SKIP_GNOME_KEYRING)); then echo "KWallet stores the passwords, not gnome-keyring"
    elif ! selected hyprland && ! pkg_installed gnome-keyring; then echo "gnome-keyring is not installed"
    fi
    return 0
}
want_fde_pam() { greetd_autologin && [[ -z $(fde_pam_reason) ]]; }

# setup_fde_pam: the two session lines from the pam_fde_boot_pw docs, in
# /etc/pam.d/greetd before pam_gnome_keyring (or, without that line, before
# the system-local-login session include). Backup kept.
setup_fde_pam() {
    step "Keyring unlock at autologin (pam_fde_boot_pw)"
    local file=/etc/pam.d/greetd so=/usr/lib/security/pam_fde_boot_pw.so tmp gkr=0
    local fde_line="session    optional     $so inject_for=gkr"
    local gkr_line="session    optional     pam_gnome_keyring.so auto_start"
    if ((DRY_RUN)); then run "insert into $file: $fde_line (+ $gkr_line if missing)"; return 0; fi
    [[ -f $so ]] || { warn "$so not found (AUR build failed?). Retry: paru -S pam-fde-boot-pw-git, then: bash install.sh"; return 0; }
    [[ -f $file ]] || { warn "$file does not exist (is greetd installed?)."; return 0; }
    if grep -qE '^[^#]*pam_fde_boot_pw' "$file"; then ok "$file already uses pam_fde_boot_pw"; return 0; fi
    grep -qE '^[[:space:]]*-?session[[:space:]].*pam_gnome_keyring\.so' "$file" && gkr=1
    backup_system "$file"
    tmp=$(mktemp)
    FDE=$fde_line GKR=$gkr_line HAS_GKR=$gkr awk '
        !done && ((ENVIRON["HAS_GKR"] == 1 && /^[[:space:]]*-?session[[:space:]].*pam_gnome_keyring\.so/) ||
                  (ENVIRON["HAS_GKR"] == 0 && /^[[:space:]]*session[[:space:]]+include[[:space:]]+system-local-login/)) {
            print "# dotfiles install.sh: unlock gnome-keyring with the LUKS password at autologin"
            print ENVIRON["FDE"]
            if (ENVIRON["HAS_GKR"] == 0) print ENVIRON["GKR"]
            done = 1
        }
        { print }' "$file" > "$tmp"
    if ! grep -qF "$fde_line" "$tmp"; then rm -f "$tmp"; warn "No session include in $file; left unchanged."; return 0; fi
    sudo install -m644 -o root -g root "$tmp" "$file"
    rm -f "$tmp"
    ok "greetd autologin unlocks the keyring with the disk password"
    info "This works when the keyring's password is the same as the LUKS password." \
         "Undo: sudo cp $file.dotfiles.bak $file"
}

run_setup_steps() {
    local id hook
    for id in "${COMPONENTS[@]}"; do
        selected "$id" || continue
        hook="setup_${id//-/_}"
        if declare -F "$hook" >/dev/null; then "$hook"; fi
    done
    want_fde_pam && setup_fde_pam
    update_grub
}

# Regenerate grub.cfg after new microcode or a new NVIDIA kernel driver, but
# only when that is safe: the file must be the generated kind, and it must
# not lose other operating systems that os-prober found earlier.
BOOT_CHANGED=0
update_grub() {
    ((BOOT_CHANGED)) && [[ $BOOTLOADER == grub ]] || return 0
    step "Updating the GRUB menu"
    local cfg=/boot/grub/grub.cfg
    if ((DRY_RUN)); then
        run "back up $cfg and run: sudo grub-mkconfig -o $cfg (if it is safe)"
        return 0
    fi
    if ! sudo grep -q 'automatically generated by grub-mkconfig' "$cfg"; then
        warn "$cfg was not made by grub-mkconfig (edited by hand?), so it is left alone. Update it yourself."
        return 0
    fi
    if sudo awk '/BEGIN .*30_os-prober/{f=1; next} /END .*30_os-prober/{f=0} f && /menuentry/{x=1} END{exit !x}' "$cfg" \
       && { ! grep -qsE '^[[:space:]]*GRUB_DISABLE_OS_PROBER=["]?false' /etc/default/grub || ! command -v os-prober >/dev/null; }; then
        warn "Your GRUB menu lists other operating systems, but os-prober is now disabled or missing:" \
             "regenerating would drop them. Left alone. Set GRUB_DISABLE_OS_PROBER=false in /etc/default/grub," \
             "then run: sudo grub-mkconfig -o $cfg"
        return 0
    fi
    backup_system "$cfg"
    if sudo grub-mkconfig -o "$cfg"; then ok "GRUB menu updated (old one: $cfg.dotfiles.bak)"; else warn "grub-mkconfig failed; the old menu is unchanged at $cfg.dotfiles.bak"; fi
}

# ============================================================================
# 4. Services
# ============================================================================
# service_blocker UNIT: why UNIT must not be enabled on this machine (empty = fine)
service_blocker() {
    case $1 in
        NetworkManager.service)        [[ -n $OTHER_NETMGR ]] && echo "$OTHER_NETMGR manages the network" ;;
        power-profiles-daemon.service) [[ -n $OTHER_POWER ]] && echo "$OTHER_POWER manages power" ;;
        systemd-timesyncd.service)     [[ -n $OTHER_TIME ]] && echo "$OTHER_TIME keeps the time" ;;
        ufw.service)                   [[ -n $OTHER_FIREWALL ]] && echo "$OTHER_FIREWALL is the firewall" ;;
        reflector.timer)               [[ $REFLECTOR == 1 ]] || echo "mirror list left as it is" ;;
        gcr-ssh-agent.socket)          [[ $ANS_GCR == 1 ]] || echo "keeping $OTHER_SSH_AGENT" ;;
        sddm.service)
            if [[ -n $EXISTING_DM && $EXISTING_DM != sddm && $ANS_DM_REPLACE != 1 ]]; then echo "$EXISTING_DM stays the login manager"; fi ;;
        greetd.service)
            if [[ -n $EXISTING_DM && $EXISTING_DM != greetd && $ANS_DM_REPLACE != 1 ]]; then echo "$EXISTING_DM stays the login manager"; fi ;;
    esac
    return 0
}

enable_services() {
    local id svc why system_units=() user_units=()
    for id in "${COMPONENTS[@]}"; do
        selected "$id" || continue
        # shellcheck disable=SC2206  # unit names contain no spaces
        system_units+=(${C_UNITS[$id]:-})
        # shellcheck disable=SC2206
        user_units+=(${C_USER_UNITS[$id]:-})
    done
    # shellcheck disable=SC2207
    selected vm-guest && system_units+=($(vm_units))
    if ((${#system_units[@]})); then
        step "Enabling system services"
        for svc in "${system_units[@]}"; do
            why=$(service_blocker "$svc")
            if [[ -n $why ]]; then ok "$svc not enabled: $why"; continue; fi
            # Only one display-manager.service: disable the old one first.
            if [[ ($svc == sddm.service || $svc == greetd.service) && -n $EXISTING_DM && $EXISTING_DM.service != "$svc" ]]; then
                run sudo systemctl disable "$EXISTING_DM.service" || true
            fi
            if run sudo systemctl enable "$svc" 2>/dev/null; then ok "$svc"; else warn "Could not enable $svc"; fi
        done
    fi
    if ((${#user_units[@]})); then
        step "Enabling user services for $TARGET_USER"
        for svc in "${user_units[@]}"; do
            why=$(service_blocker "$svc")
            if [[ -n $why ]]; then ok "$svc not enabled: $why"; continue; fi
            if enable_user_unit "$svc"; then ok "$svc"; else warn "Could not enable $svc"; fi
        done
    fi
}

# enable_user_unit UNIT: systemctl --user enable, or, when the user's systemd
# instance isn't reachable (another user, no session bus), the same
# <WantedBy>.wants symlinks made by hand.
enable_user_unit() {
    local unit=$1 file="" f t linked=0
    if ((! OTHER && ! IN_CHROOT)) && run systemctl --user enable "$unit" 2>/dev/null; then return 0; fi
    for f in "/etc/systemd/user/$unit" "/usr/lib/systemd/user/$unit"; do
        if [[ -f $f ]]; then file=$f; break; fi
    done
    if [[ -z $file ]]; then
        if ((DRY_RUN)); then run "link $unit into $CONFIG/systemd/user"; return 0; fi
        return 1
    fi
    # shellcheck disable=SC2013  # WantedBy= holds space-separated unit names
    for t in $(sed -n 's/^WantedBy=//p' "$file"); do
        urun mkdir -p "$CONFIG/systemd/user/$t.wants"
        urun ln -sfn "$file" "$CONFIG/systemd/user/$t.wants/$unit"
        linked=1
    done
    ((linked))
}

# ============================================================================
# Summary
# ============================================================================
summary() {
    write_restore_script
    step "Finished"
    if selected hyprland; then
        local dm
        dm=$(chosen_dm)
        echo "Reboot, and log in to the Hyprland session${dm:+ at the ${C_TITLE[$dm]} screen}."
    else
        echo "Reboot (or log out and back in) to use the new shell and settings."
    fi
    echo
    echo "Still to do by hand (GUIDE.md, \"After installing\"):"
    selected hyprland && echo "  - Check hypr/config/monitor.lua and input.lua for this machine's hardware"
    selected fingerprint && echo "  - Enroll a finger:  fprintd-enroll -f right-index-finger   (test: fprintd-verify)"
    selected ssh-gpg && echo "  - Create keys if you need them:  ssh-keygen -t ed25519   /   gpg --full-generate-key"
    selected printing && echo "  - Add printers:  system-config-printer"
    selected firmware && echo "  - Firmware updates:  fwupdmgr get-updates, then fwupdmgr update"
    if selected scripts; then
        case $SCRIPTS_STATUS in
            cloned*|updated*|would*) echo "Scripts: $SCRIPTS_STATUS" ;;
            *) warn "Scripts: ${SCRIPTS_STATUS:-not cloned}" ;;
        esac
    fi
    if uexec test -d "$BACKUP_DIR" 2>/dev/null; then
        echo "Previous files were saved to: $BACKUP_DIR"
        echo "To undo the file changes:      bash $BACKUP_DIR/restore.sh"
    fi
    ((DRY_RUN)) || echo "Full log: $LOG"
    return 0
}

main() {
    if ((LIST_ONLY)); then list_components; exit 0; fi
    load_lists
    preflight
    # The system check comes first: every later question depends on it.
    ((DRY_RUN)) || sudo -v   # once; the check reads some root-only files
    scan_system
    show_system_check
    choose_target
    check_permissions
    scan_user

    choose_install_type
    confirm_selection
    start_session

    ((DO_PACKAGES)) && install_packages
    deploy_configs
    run_setup_steps
    enable_services
    summary
}

# Run unless sourced (tests source the file to call single functions).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main; fi
