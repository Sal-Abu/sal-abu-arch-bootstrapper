#!/bin/sh
# Session switcher for Noctalia.
#   - Pick an existing session to resume it (switches VT, no new login).
#   - Pick "Open login screen" to log in as a user who has no session yet:
#     SDDM/LightDM through their D-Bus API, greetd through a second greeter
#     (greetd-switch-user.service, installed by install.sh).
# The session you leave keeps running. Nothing here locks, logs out or
# terminates any session.
# Usage: switch-user.sh   (no options; bound to the Noctalia bar button)

set -eu

cancel='Cancel'
greeter='Open login screen (user without a session)'
self=${XDG_SESSION_ID:-}
switch_unit=greetd-switch-user.service

prop() { printf '%s\n' "$info" | sed -n "s/^$1=//p"; }

notify() {
  printf 'switch-user: %s\n' "$1" >&2
  if command -v notify-send >/dev/null 2>&1; then notify-send 'Switch user' "$1"; fi
}

# A session is resumable only while logind reports it as logged in.
# "closing" means the user logged out but leftover processes keep the
# session scope alive, so it must not be offered.
resumable() { case $1 in online|active) return 0 ;; *) return 1 ;; esac; }

# How a login screen can be opened: dm (SDDM, LightDM), greetd, or nothing.
greeter_method() {
  if busctl --system list --no-legend 2>/dev/null |
       awk '$1 == "org.freedesktop.DisplayManager" {f = 1} END {exit !f}'; then
    echo dm
  elif [ -e "/etc/systemd/system/$switch_unit" ] || [ -e "/usr/lib/systemd/system/$switch_unit" ]; then
    echo greetd
  fi
  return 0
}

# One line per resumable session: local, user-class, not the current one.
sessions() {
  loginctl list-sessions --no-legend | while read -r id rest; do
    [ "$id" = "$self" ] && continue
    info=$(loginctl show-session "$id" -p Name -p Class -p Remote -p Type -p VTNr -p State 2>/dev/null) || continue
    [ "$(prop Class)" = user ] && [ "$(prop Remote)" = no ] || continue
    resumable "$(prop State)" || continue
    printf 'Resume: %s  vt%s  %s  [%s]\n' "$(prop Name)" "$(prop VTNr)" "$(prop Type)" "$id"
  done
}

# The session of a greeter that is already running (the second greetd's).
greeter_session() {
  loginctl list-sessions --no-legend | while read -r id rest; do
    info=$(loginctl show-session "$id" -p Name -p Class -p State 2>/dev/null) || continue
    { [ "$(prop Class)" = greeter ] || [ "$(prop Name)" = greeter ]; } || continue
    resumable "$(prop State)" || continue
    printf '%s\n' "$id"
    break
  done
}

open_greeter() {
  case $1 in
    dm)
      busctl --system call org.freedesktop.DisplayManager \
        /org/freedesktop/DisplayManager/Seat0 \
        org.freedesktop.DisplayManager.Seat SwitchToGreeter ||
        notify 'The login manager did not open its login screen.'
      ;;
    greetd)
      gid=$(greeter_session)
      if [ -n "$gid" ]; then
        loginctl activate "$gid" || notify 'Could not switch to the login screen.'
      else
        # vt = "next" with switch = true: greetd moves to a free VT itself.
        systemctl start --no-block "$switch_unit" ||
          notify "Could not start $switch_unit (see: journalctl -u $switch_unit)."
      fi
      ;;
  esac
}

method=$(greeter_method)

# "Cancel" is first so a stray Enter does nothing. Escape also cancels.
# The login screen entry is only shown when it can work.
choice=$({ printf '%s\n' "$cancel"; [ -z "$method" ] || printf '%s\n' "$greeter"; sessions; } |
  fuzzel --dmenu --only-match --prompt 'Switch to: ' \
    --lines 8 --minimal-lines --width 44) || exit 0

case $choice in
  "$greeter")
    open_greeter "$method"
    ;;
  'Resume: '*)
    id=$(printf '%s\n' "$choice" | sed 's/.*\[\(.*\)\]$/\1/')
    # The session may have logged out while the menu was open.
    resumable "$(loginctl show-session "$id" -p State --value 2>/dev/null)" || exit 0
    loginctl activate "$id"
    ;;
esac
