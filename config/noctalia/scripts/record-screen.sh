#!/usr/bin/env bash
# gsr-record: fuzzel front end for gpu-screen-recorder on Hyprland.
#
# Usage:
#   gsr-record            open the menu (start menu when idle, stop/pause menu when recording)
#   gsr-record start      start menu even if you bound this to a separate key
#   gsr-record quick      record the focused monitor with desktop audio, no menus
#   gsr-record stop       stop and save the current recording
#   gsr-record pause      pause or resume the current recording
#   gsr-record status     print "idle", "recording" or "paused" (exit 1 when idle)
#   gsr-record bar-reset  put the Noctalia button back to its idle look
#
# Needs: gpu-screen-recorder, fuzzel, hyprctl, jq, slurp (region mode), notify-send (optional).
#
# Installed to ~/.config/noctalia/scripts/ by the dotfiles. The bar widget is
# the Noctalia plugin in ../plugins/gsr_fuzzel, which reads the state file
# this script writes ($XDG_RUNTIME_DIR/gsr-record/state).

set -uo pipefail

# ---- settings (override through the environment) ---------------------------
GSR_DIR="${GSR_DIR:-$HOME/Videos/Recordings}"
GSR_FPS="${GSR_FPS:-60}"
GSR_CONTAINER="${GSR_CONTAINER:-mp4}"
GSR_QUALITY="${GSR_QUALITY:-very_high}"      # medium | high | very_high | ultra
GSR_AUDIO_CODEC="${GSR_AUDIO_CODEC:-opus}"   # opus | aac | flac
GSR_EXTRA_ARGS="${GSR_EXTRA_ARGS:-}"         # appended verbatim, word-split
GSR_BIN="${GSR_BIN:-gpu-screen-recorder}"
# Name of a Noctalia custom_button ([widget.<name>]) to restyle while recording.
# Empty by default: the gsr_fuzzel plugin widget shows the state by itself.
# Only set this if you use a plain custom_button instead of the plugin.
GSR_BAR_WIDGET="${GSR_BAR_WIDGET-}"

RUN_DIR="${XDG_RUNTIME_DIR:-/tmp}/gsr-record"
STATE="$RUN_DIR/state"
LOG="$RUN_DIR/last.log"

# ---- helpers ----------------------------------------------------------------
notify() {
    command -v notify-send >/dev/null 2>&1 || return 0
    notify-send -a "Screen recorder" -i media-record "$@"
}

die() {
    notify -u critical "Recording failed" "$1"
    printf 'gsr-record: %s\n' "$1" >&2
    exit 1
}

# menu PROMPT LINES...  -> prints the chosen line, returns 1 on Escape
menu() {
    local prompt=$1
    shift
    local width=0 line
    for line in "$@"; do ((${#line} > width)) && width=${#line}; done
    ((width < 30)) && width=30
    ((width > 90)) && width=90
    printf '%s\n' "$@" | fuzzel --dmenu --prompt "$prompt  " \
        --lines "$(($# > 15 ? 15 : $#))" --width "$((width + 4))"
}

state_get() {
    [[ -f $STATE ]] || return 1
    sed -n "s/^$1=//p" "$STATE" | head -n1
}

state_set() {
    local key=$1 value=$2
    if grep -q "^$key=" "$STATE" 2>/dev/null; then
        sed -i "s|^$key=.*|$key=$value|" "$STATE"
    else
        printf '%s=%s\n' "$key" "$value" >>"$STATE"
    fi
}

recorder_pid() {
    local pid
    pid=$(state_get pid) || pid=""
    if [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null; then
        printf '%s\n' "$pid"
        return 0
    fi
    # Stale state file from a crash or reboot.
    [[ -f $STATE ]] && rm -f "$STATE"
    # A recorder started outside this script still counts.
    pgrep -x -n gpu-screen-reco 2>/dev/null
}

is_recording() { recorder_pid >/dev/null; }

focused_monitor() {
    hyprctl -j monitors 2>/dev/null | jq -r '.[] | select(.focused) | .name' | head -n1
}

# bar_state idle|recording|paused: restyle the Noctalia custom_button.
# config-set writes the value to ~/.config/noctalia/settings.toml and reloads.
bar_state() {
    [[ -n $GSR_BAR_WIDGET ]] && command -v noctalia >/dev/null 2>&1 || return 0
    local glyph color label
    case $1 in
        recording) glyph=player-record color=error     label=REC ;;
        paused)    glyph=player-pause  color=secondary label=PAUSED ;;
        *)         glyph=video         color=on_surface label="" ;;
    esac
    local w="widget.$GSR_BAR_WIDGET"
    noctalia msg config-set "$w.glyph" "'$glyph'" >/dev/null 2>&1
    noctalia msg config-set "$w.color" "'$color'" >/dev/null 2>&1
    noctalia msg config-set "$w.label" "'$label'" >/dev/null 2>&1
}

# ---- stop / pause -----------------------------------------------------------
cmd_stop() {
    local pid
    pid=$(recorder_pid) || { notify "Nothing to stop" "No recording is running."; return 1; }
    # gpu-screen-recorder finalises the file on SIGINT.
    kill -INT "$pid"
    for _ in $(seq 1 100); do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.1
    done
    notify -u critical "Recorder still running" "PID $pid did not exit after 10 s. Check $LOG"
    return 1
}

cmd_pause() {
    local pid now paused at total
    pid=$(recorder_pid) || { notify "Nothing to pause" "No recording is running."; return 1; }
    # SIGUSR2 toggles pause inside gpu-screen-recorder.
    kill -USR2 "$pid"
    [[ -f $STATE ]] || return 0
    now=$(date +%s)
    paused=$(state_get paused)
    if [[ $paused == 1 ]]; then
        at=$(state_get paused_at)
        total=$(state_get paused_total)
        state_set paused_total "$(( ${total:-0} + now - ${at:-now} ))"
        state_set paused 0
        bar_state recording
        notify "Recording resumed"
    else
        state_set paused_at "$now"
        state_set paused 1
        bar_state paused
        notify "Recording paused"
    fi
}

cmd_status() {
    if ! is_recording; then
        echo idle
        return 1
    fi
    [[ $(state_get paused) == 1 ]] && echo paused || echo recording
}

# ---- source pickers ---------------------------------------------------------
pick_video() {
    local focused choice
    focused=$(focused_monitor)
    local -a opts=()
    [[ -n $focused ]] && opts+=("Focused monitor ($focused)")
    opts+=("Region (drag with slurp)")
    local m
    while IFS= read -r m; do
        [[ -n $m && $m != "$focused" ]] && opts+=("Monitor: $m")
    done < <(hyprctl -j monitors 2>/dev/null | jq -r '.[].name')
    opts+=("Window or screen via portal")

    choice=$(menu "Record" "${opts[@]}") || return 1
    case $choice in
        "Focused monitor"*)
            VIDEO_ARGS=(-w "$focused"); VIDEO_DESC="monitor $focused" ;;
        "Region"*)
            local geom
            geom=$(slurp -f "%wx%h+%x+%y") || return 1
            VIDEO_ARGS=(-w region -region "$geom"); VIDEO_DESC="region $geom" ;;
        "Monitor: "*)
            m=${choice#Monitor: }
            VIDEO_ARGS=(-w "$m"); VIDEO_DESC="monitor $m" ;;
        *portal*)
            VIDEO_ARGS=(-w portal); VIDEO_DESC="portal selection" ;;
        *) return 1 ;;
    esac
}

# Fills SRC_IDS (values passed to -a) and SRC_LABELS (human text).
list_audio_sources() {
    SRC_IDS=() SRC_LABELS=()
    local line name desc
    while IFS= read -r line; do
        [[ -z $line ]] && continue
        name=${line%%|*}
        desc=${line#*|}
        [[ $desc == "$line" ]] && desc=$name
        SRC_IDS+=("$name")
        SRC_LABELS+=("Device: $desc")
    done < <("$GSR_BIN" --list-audio-devices 2>/dev/null)
    # Per-application capture needs PipeWire; the list is empty otherwise.
    while IFS= read -r line; do
        [[ -z $line ]] && continue
        SRC_IDS+=("app:$line")
        SRC_LABELS+=("App: $line")
    done < <("$GSR_BIN" --list-application-audio 2>/dev/null)
}

# TRACKS is an array; each element is one audio track, sources joined with "|".
print_tracks() {
    local i
    if ((${#TRACKS[@]} == 0)); then
        echo "no audio"
        return
    fi
    for i in "${!TRACKS[@]}"; do
        printf 'track %d: %s\n' "$((i + 1))" "${TRACKS[$i]//|/ + }"
    done
}

build_custom_tracks() {
    list_audio_sources
    ((${#SRC_IDS[@]})) || { notify "No audio sources" "gpu-screen-recorder listed no devices."; return 1; }
    TRACKS=()
    local choice i idx track_choice
    while :; do
        local -a opts=("Done") summary
        mapfile -t summary < <(print_tracks)
        for i in "${summary[@]}"; do opts+=("  = $i"); done
        opts+=("${SRC_LABELS[@]}")
        choice=$(menu "Add source" "${opts[@]}") || return 1
        [[ $choice == Done ]] && break
        [[ $choice == "  = "* ]] && continue

        idx=-1
        for i in "${!SRC_LABELS[@]}"; do
            [[ ${SRC_LABELS[$i]} == "$choice" ]] && { idx=$i; break; }
        done
        ((idx < 0)) && continue

        local -a track_opts=()
        for i in "${!TRACKS[@]}"; do
            track_opts+=("Mix into track $((i + 1)) (${TRACKS[$i]//|/ + })")
        done
        track_opts+=("New track $((${#TRACKS[@]} + 1))")
        if ((${#TRACKS[@]} == 0)); then
            track_choice="New track 1"
        else
            track_choice=$(menu "Track for ${SRC_LABELS[$idx]}" "${track_opts[@]}") || continue
        fi
        if [[ $track_choice == "New track"* ]]; then
            TRACKS+=("${SRC_IDS[$idx]}")
        else
            i=${track_choice#Mix into track }
            i=$((${i%% *} - 1))
            TRACKS[i]="${TRACKS[$i]}|${SRC_IDS[$idx]}"
        fi
    done
}

pick_audio() {
    local choice
    choice=$(menu "Audio" \
        "Desktop audio (1 track)" \
        "Desktop + mic mixed (1 track)" \
        "Desktop + mic separate (2 tracks)" \
        "Microphone only (1 track)" \
        "No audio" \
        "Custom: pick devices, apps and tracks...") || return 1
    case $choice in
        "Desktop audio"*)         TRACKS=("default_output") ;;
        "Desktop + mic mixed"*)   TRACKS=("default_output|default_input") ;;
        "Desktop + mic separate"*) TRACKS=("default_output" "default_input") ;;
        "Microphone only"*)       TRACKS=("default_input") ;;
        "No audio")               TRACKS=() ;;
        "Custom"*)                build_custom_tracks || return 1 ;;
        *) return 1 ;;
    esac
}

# ---- start ------------------------------------------------------------------
launch() {
    mkdir -p "$GSR_DIR" "$RUN_DIR" || die "Cannot create $GSR_DIR"
    local out="$GSR_DIR/recording_$(date +%Y%m%d_%H%M%S).$GSR_CONTAINER"

    local -a cmd=("$GSR_BIN" "${VIDEO_ARGS[@]}" -f "$GSR_FPS" -q "$GSR_QUALITY" -c "$GSR_CONTAINER")
    local t
    for t in "${TRACKS[@]}"; do cmd+=(-a "$t"); done
    ((${#TRACKS[@]})) && cmd+=(-ac "$GSR_AUDIO_CODEC")
    # shellcheck disable=SC2206
    [[ -n $GSR_EXTRA_ARGS ]] && cmd+=($GSR_EXTRA_ARGS)
    cmd+=(-o "$out")

    local tracks_desc
    tracks_desc=$(print_tracks | paste -sd ';' -)

    {
        printf '=== %s ===\n' "$(date '+%F %T')"
        printf '%q ' "${cmd[@]}"
        printf '\n'
    } >"$LOG"

    # Detached supervisor: owns the recorder, cleans up and reports when it exits.
    (
        trap '' HUP
        # Job control gives the recorder its own process group with SIGINT
        # at default; without it bash starts background jobs with SIGINT ignored.
        set -m
        "${cmd[@]}" >>"$LOG" 2>&1 &
        gpid=$!
        {
            echo "pid=$gpid"
            echo "start=$(date +%s)"
            echo "file=$out"
            echo "target=$VIDEO_DESC"
            echo "tracks=$tracks_desc"
            echo "paused=0"
            echo "paused_at=0"
            echo "paused_total=0"
        } >"$STATE"
        wait "$gpid"
        rc=$?
        rm -f "$STATE"
        bar_state idle
        # 0 = normal stop, 130 = SIGINT exit path on some builds.
        if [[ -s $out ]] && ((rc == 0 || rc == 130)); then
            notify "Recording saved" "$out"
        else
            notify -u critical "Recording failed (exit $rc)" "$(tail -n 3 "$LOG")"
        fi
    ) </dev/null >/dev/null 2>&1 &
    disown

    sleep 0.5
    local pid
    pid=$(state_get pid 2>/dev/null) || pid=""
    if [[ -z $pid ]] || ! kill -0 "$pid" 2>/dev/null; then
        die "gpu-screen-recorder exited at once. See $LOG"
    fi
    bar_state recording
    notify "Recording started" "$VIDEO_DESC, $GSR_FPS fps"$'\n'"${tracks_desc//;/$'\n'}"
}

cmd_start() {
    is_recording && { notify "Already recording" "Stop the current recording first."; return 1; }
    pick_video || return 1
    pick_audio || return 1

    while :; do
        local -a opts=("Start recording" "Change audio" "Change video" "Cancel")
        local -a summary
        mapfile -t summary < <(print_tracks)
        opts+=("  - video: $VIDEO_DESC @ $GSR_FPS fps")
        local s
        for s in "${summary[@]}"; do opts+=("  - $s"); done
        opts+=("  - file: $GSR_DIR/recording_<time>.$GSR_CONTAINER")

        case $(menu "Confirm" "${opts[@]}") in
            "Start recording") launch; return ;;
            "Change audio")    pick_audio ;;
            "Change video")    pick_video ;;
            "Cancel" | "")     return 1 ;;
        esac
    done
}

cmd_quick() {
    is_recording && { cmd_stop; return; }
    local m
    m=$(focused_monitor)
    [[ -n $m ]] || die "Could not detect the focused monitor."
    VIDEO_ARGS=(-w "$m"); VIDEO_DESC="monitor $m"
    TRACKS=("default_output")
    launch
}

cmd_menu() {
    if is_recording; then
        local pause_label="Pause"
        [[ $(state_get paused) == 1 ]] && pause_label="Resume"
        case $(menu "Recording" "Stop and save" "$pause_label" "Keep recording") in
            "Stop and save") cmd_stop ;;
            "Pause" | "Resume") cmd_pause ;;
        esac
    else
        cmd_start
    fi
}

# ---- main -------------------------------------------------------------------
for dep in "$GSR_BIN" fuzzel hyprctl jq; do
    command -v "$dep" >/dev/null 2>&1 || die "Missing dependency: $dep"
done

case ${1:-menu} in
    menu)   cmd_menu ;;
    start)  cmd_start ;;
    quick)  cmd_quick ;;
    stop)   cmd_stop ;;
    pause)  cmd_pause ;;
    toggle) is_recording && cmd_stop || cmd_start ;;
    status) cmd_status ;;
    bar-reset) bar_state idle ;;
    *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
