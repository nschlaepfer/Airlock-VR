#!/bin/bash
# Fallout 4 VR, Mac triage A (docs/FALLOUT4VR.md section 4, step 2): run the game in the CrossOver "Steam" bottle with
# Wine logging, and sample its memory. Mac-side testing only; nothing from the bottle ships.
#
#   tools/f4vr_mac_triage.sh check                 bottle, Steam, the game's install and free disk
#   tools/f4vr_mac_triage.sh steam   [label]       start Steam (it must not be running) and launch 611660 through it
#   tools/f4vr_mac_triage.sh direct  [label]       launch Fallout4VR.exe directly, with Steam already running
#   tools/f4vr_mac_triage.sh summarize <run folder>  (re)write a run's summary.txt from its logs
#   tools/f4vr_mac_triage.sh runtime [status | airlock [DLL] | steamvr]   the OpenVR runtime the bottle names (below)
#   tools/f4vr_mac_triage.sh steam-restart         quit Steam in the bottle, let the bottle stop, start Steam again
#                                                  (-silent, no logging) and wait until it is signed in
#   tools/f4vr_mac_triage.sh control <run|last> <command...>   append a line to a --control run's control file and show
#                                                  what the runtime logged for it ("-" reads lines from stdin)
#   tools/f4vr_mac_triage.sh capture <run|last> [name]         the game's window now, as <run>/<name>.jpg
#   tools/f4vr_mac_triage.sh scenes  <run|last>                peak memory per scene, between "mark scene <name>" lines
#
# Options, before the mode: --net (log HTTP and TLS calls), --no-gstreamer (the headset's audio case: winegstreamer
# off, xaudio2 logged), --native-crt (Microsoft's msvcr110.dll from the bottle's system32 in place of Wine's, whose
# Concurrency Runtime is missing what a NEW game calls, plus KLVR_WIN_SERIAL_FLUSH=1, without which Microsoft's
# deadlocks under CrossOver in the first load), --native-xaudio (Microsoft's XAudio2_7.dll from system32, which decodes
# the game's xWMA voice and sounds; CrossOver's GStreamer cannot), --backend d3dmetal|dxmt (this run only, through
# CX_GRAPHICS_BACKEND),
# --channels LIST (more Wine debug channels, e.g. +file; best with `direct`, so Steam's own start-up is not traced),
# --steam-env (for `direct`: set SteamAppId/SteamGameId as Steam does, so the game does not hand itself to Steam),
# --env 'K=V ...' (more variables for the game, such as the Airlock runtime's KLVR_* knobs: split as a shell splits
# words, so no space inside a value and forward slashes in a Windows path), --stop-after N (end the run N seconds after
# the game appears: its window is captured first if macOS lets this shell record the screen, then the game and any
# winedbg are stopped), --control (steer the game while it runs: the run folder gets control.txt, passed to Airlock's
# runtime as KLVR_HOST_CONTROL, which runs each line appended to it; the grammar is at the top of
# klepton/runtime/openvr/platform/klvr_control_win32.c).
#
# Steering a --control run (start it detached, then from another shell):
#   control last press r a 0.3        a button for 0.3 s; also hold, release, touch, stick <hand> <x> <y> [<s>],
#                                     trigger/grip <hand> <value> [<s>], head yaw/pitch/roll/pos (dyaw... to change),
#                                     hand <hand> ... (relative to the head), text <name> (the SteamVR keyboard's answer
#                                     with KLVR_KEYBOARD=1), keyboard off|default|1, wait <s>, reset, mark <text>
#   control last mark scene house     a scene boundary for `scenes` (also any milestone: mark ...)
#   capture last after-press          <run>/after-press.jpg
# Each control line and capture is also journaled with the Mac's clock in <run>/control-journal.txt, the clock
# memory.csv uses, so `scenes` can cut memory.csv at the scene marks.
# Set the bottle's HKCU\Software\Wine\WineDbg ShowCrashDialog to 0 so a crash's backtrace lands in wine.log.
#
# The OpenVR runtime: the game's own openvr_api.dll reads the runtime folder from the bottle's
# C:\users\crossover\AppData\Local\openvr\openvrpaths.vrpath ("runtime", first entry) and loads
# <runtime>\bin\vrclient_x64.dll. `runtime airlock [DLL]` installs Airlock's runtime (the OpenVR shim built as a Windows
# DLL with a null display: `make win64` in klepton/runtime/openvr, whose build is the default DLL) as
# C:\AirlockVR\bin\vrclient_x64.dll, with a copy in bin\win64\, saves the file once as openvrpaths.vrpath.steamvr-backup
# and points it at C:\AirlockVR. `runtime steamvr` puts the saved file back. Every run passes KLVR_LOG_FILE, so Airlock's
# runtime, when registered, also writes its log into the run folder (klvr.log).
#
# CrossOver's wine wrapper ignores WINEDEBUG and drops WINEDLLOVERRIDES: logging goes through its --cx-log (which also
# turns on its default channels: +timestamp,+pid,+seh,+unwind,+process,+module,+loaddll,+threadname) and --debugmsg,
# and overrides through --env.
#
# Each run writes sessions/f4vr-mac/<time>-<label>/: wine.log (CrossOver's defaults and the chosen channels), memory.csv
# (resident memory every second for the game, Wine's own processes and the Steam client, plus the game's physical
# footprint every 5 s), klvr.log (Airlock's runtime, when registered) and summary.txt (peaks, the d3d11 and openvr DLLs
# loaded, the runtime's interfaces, NOT IMPLEMENTED methods and status lines, the last lines before exit).
# Ctrl-C ends a run; Steam keeps running. So does the bottle a `steam` run started, and with it that run's log: its
# wineserver, its Windows services and Steam itself keep writing their stderr into the run's wine.log for as long as
# the bottle lives (on 2026-10-22 CrossOver's "msync: warn: node memory pool exhausted" filled one at 2 MB/s, 6 GB in
# 80 minutes). `check` and `direct` warn when the bottle writes into a run folder; restart Steam without logging then
# (quit it, let the bottle stop, and start `wine --bottle Steam 'C:\Program Files (x86)\Steam\steam.exe' -silent`).
set -euo pipefail

BOTTLE="Steam"
CX="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin"
PREFIX="$HOME/Library/Application Support/CrossOver/Bottles/$BOTTLE"
STEAM_WIN='C:\Program Files (x86)\Steam\steam.exe'
APP=611660
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

VRPATH_DIR="$PREFIX/drive_c/users/crossover/AppData/Local/openvr"
VRPATH="$VRPATH_DIR/openvrpaths.vrpath"
AIRLOCK_VR="$PREFIX/drive_c/AirlockVR"
WIN_DLL="$ROOT/klepton/runtime/openvr/build/win64/vrclient_x64.dll"

channels=""
overrides=""
steam_env=""
extra_env=""
stop_after=""
control=""
gfx=""
backend="(bottle setting)"
while [[ $# -gt 0 && $1 == --* ]]; do
    case $1 in
        --net) channels+="${channels:+,}+winhttp,+wininet,+secur32"; shift ;;
        --no-gstreamer) channels+="${channels:+,}+xaudio2"; overrides+="${overrides:+;}winegstreamer=d"; shift ;;
        # Wine's own msvcr110 lacks the Concurrency Runtime's task collections: a NEW game aborted 16 s into its
        # first load on msvcr110.?_NewCollection@_AsyncTaskCollection@details@Concurrency@@... (2026-10-22). The
        # bottle's system32 holds Microsoft's own msvcr110.dll (Steam's VC++ 2012 redistributable); this loads it.
        # Its workers call FlushProcessWriteBuffers from several threads at once, which deadlocks under CrossOver
        # 26.3 on this Mac (four or more callers): Airlock's runtime serialises the call (KLVR_WIN_SERIAL_FLUSH=1).
        --native-crt) overrides+="${overrides:+;}msvcr110=n,b"; extra_env+="${extra_env:+ }KLVR_WIN_SERIAL_FLUSH=1"; shift ;;
        # CrossOver 26.3's GStreamer has no WMA decoder ("GStreamer doesn't support WMA decoding"), so Wine's own
        # XAudio2 plays none of the game's xWMA voice and sounds. The bottle's system32 holds Microsoft's
        # XAudio2_7.dll (the DirectX June 2010 redistributable), which decodes xWMA itself; this loads it.
        --native-xaudio) overrides+="${overrides:+;}xaudio2_7=n,b"; shift ;;
        # Started outside Steam, the game asks Steam to relaunch it (steam://run/611660) unless it finds the variables
        # Steam itself sets for a game it launches. Ownership is still checked against the running, signed-in client.
        --steam-env) steam_env="SteamAppId=$APP SteamGameId=$APP"; shift ;;
        # CrossOver applies the bottle's [EnvironmentVariables] before --env, so this switches one run only (and the
        # processes it starts, such as SteamVR's) without touching the bottle's Graphics setting.
        --backend) backend=$2; gfx=$2; shift 2 ;;
        --channels) channels+="${channels:+,}$2"; shift 2 ;;
        --env) extra_env+="${extra_env:+ }$2"; shift 2 ;;
        --stop-after) stop_after=$2; shift 2 ;;
        --control) control=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done
mode=${1:-check}; label=${2:-$mode}

steam_dir() { echo "$PREFIX/drive_c/Program Files (x86)/Steam"; }

# The game's install folder, from whichever Steam library holds its manifest (libraryfolders.vdf paths are Windows
# paths; map them through the bottle's dosdevices links).
game_dir() {
    local vdf lib dos manifest
    vdf="$(steam_dir)/steamapps/libraryfolders.vdf"
    [[ -f $vdf ]] || return 1
    while IFS= read -r lib; do
        dos="$PREFIX/dosdevices/$(echo "${lib:0:1}" | tr 'A-Z' 'a-z'):${lib:2}"
        dos="${dos//\\\\//}"; dos="${dos//\\//}"
        manifest="$dos/steamapps/appmanifest_$APP.acf"
        if [[ -f $manifest ]]; then
            echo "$dos/steamapps/common/$(sed -n 's/.*"installdir"[[:space:]]*"\(.*\)"/\1/p' "$manifest")"
            return 0
        fi
    done < <(sed -n 's/.*"path"[[:space:]]*"\(.*\)"/\1/p' "$vdf")
    return 1
}

# The bottle's wineserver still writing into a run folder (a `steam` run's --cx-log), if it is.
bottle_log_warning() {
    local f
    f=$(lsof -a -c wineserver -d 2 -Fn 2>/dev/null | sed -n 's/^n//p' | grep -F "$ROOT/sessions/" | head -1 || true)
    if [[ -n $f ]]; then
        echo "WARNING: the bottle's wineserver writes its stderr into $f ($(du -h "$f" | cut -f1)); restart Steam" \
             "without logging (see the header)" >&2
    fi
}

check() {
    bottle_log_warning
    echo "CrossOver: $(defaults read /Applications/CrossOver.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo missing)"
    [[ -d $PREFIX ]] && echo "bottle: $BOTTLE ($(sed -n 's/^"CX_GRAPHICS_BACKEND" = "\(.*\)"/\1/p' "$PREFIX/cxbottle.conf"))" \
        || { echo "bottle $BOTTLE: missing"; return 1; }
    [[ -f "$(steam_dir)/steam.exe" ]] && echo "Steam client: installed" || echo "Steam client: missing"
    pgrep -qf 'steam\.exe' && echo "Steam: running" || echo "Steam: not running"
    if dir=$(game_dir) && [[ -f "$dir/Fallout4VR.exe" ]]; then
        echo "Fallout 4 VR: $dir ($(du -sh "$dir" | cut -f1))"
    else
        echo "Fallout 4 VR: not installed in any of the bottle's Steam libraries"
    fi
    echo "free disk: $(df -h "$HOME" | awk 'NR==2 {print $4}')"
    runtime_status
}

# Which OpenVR runtime the bottle's openvrpaths.vrpath names, and Airlock's installed copies.
runtime_status() {
    if [[ -f $VRPATH ]]; then
        echo "OpenVR runtime: $(python3 -I -c 'import json, sys; print((json.load(open(sys.argv[1])).get("runtime") or ["(none)"])[0])' "$VRPATH")"
    else
        echo "OpenVR runtime: none (no openvrpaths.vrpath)"
    fi
    local d
    for d in bin bin/win64; do
        if [[ -f $AIRLOCK_VR/$d/vrclient_x64.dll ]]; then
            echo "  C:\\AirlockVR\\${d//\//\\}\\vrclient_x64.dll: sha256 $(shasum -a 256 "$AIRLOCK_VR/$d/vrclient_x64.dll" | cut -c1-16)"
        fi
    done
    if [[ -f $VRPATH.steamvr-backup ]]; then
        echo "  saved original: openvrpaths.vrpath.steamvr-backup (runtime steamvr puts it back)"
    fi
}

runtime_airlock() {
    local dll=${1:-$WIN_DLL}
    [[ -f $dll ]] || { echo "no DLL at $dll (make win64 in klepton/runtime/openvr)" >&2; exit 1; }
    mkdir -p "$AIRLOCK_VR/bin/win64" "$VRPATH_DIR"
    # A new file renamed over the old one, never rewritten in place: a process that has the DLL loaded (Steam's own
    # client loads whichever runtime is registered) keeps its mapping of the old file.
    local d
    for d in bin bin/win64; do
        cp "$dll" "$AIRLOCK_VR/$d/.vrclient_x64.dll.new"
        mv -f "$AIRLOCK_VR/$d/.vrclient_x64.dll.new" "$AIRLOCK_VR/$d/vrclient_x64.dll"
    done
    if [[ -f $VRPATH && ! -f $VRPATH.steamvr-backup ]]; then cp -p "$VRPATH" "$VRPATH.steamvr-backup"; fi
    python3 -I - "$VRPATH" <<'PY'
import json, os, sys
path = sys.argv[1]
reg = json.load(open(path)) if os.path.exists(path) else {"config": [], "jsonid": "vrpathreg", "log": [], "version": 1}
reg["runtime"] = ["C:\\AirlockVR"]
with open(path, "w") as f:
    json.dump(reg, f, indent="\t")
    f.write("\n")
PY
    runtime_status
}

runtime_steamvr() {
    [[ -f $VRPATH.steamvr-backup ]] || { echo "nothing to put back: no openvrpaths.vrpath.steamvr-backup" >&2; exit 1; }
    cp -p "$VRPATH.steamvr-backup" "$VRPATH"
    runtime_status
}

# The game's window's CGWindowID, from the window list (a Swift snippet: about a second to compile and run).
window_id() {
    swift - 2>/dev/null <<'SWIFT' || true
import CoreGraphics
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
for w in list {
    let owner = ((w[kCGWindowOwnerName as String] as? String) ?? "").lowercased()
    let name = ((w[kCGWindowName as String] as? String) ?? "").lowercased()
    if owner.contains("fallout4vr") || name.contains("fallout4vr") || name.contains("fallout 4") {
        print(w[kCGWindowNumber as String] ?? "")
        break
    }
}
SWIFT
}

# The game's window into a file (PNG, or JPEG for a .jpg name), if macOS lets this shell record the screen; skipped
# quietly otherwise. The window's id is kept in the run folder (.window-id) and looked up again if it stops working.
snapshot() {
    local out=$1 id="" cache fmt=png
    cache="$(dirname "$out")/.window-id"
    [[ $out == *.jpg ]] && fmt=jpg
    [[ -f $cache ]] && id=$(cat "$cache")
    if ! { [[ -n $id ]] && screencapture -x -o -t "$fmt" -l "$id" "$out" 2>/dev/null && [[ -s $out ]]; }; then
        id=$(window_id)
        [[ -n $id ]] && echo "$id" > "$cache"
        [[ -n $id ]] && screencapture -x -o -t "$fmt" -l "$id" "$out" 2>/dev/null || true
    fi
    if [[ -s $out ]]; then
        echo "captured the game's window (CGWindowID $id): $out"
    else
        rm -f "$out"
        echo "no capture of the game's window (${id:+window $id; }not permitted, or no window found)"
        return 1
    fi
}

# One CSV row a second: resident memory (MB) of the game, of Wine's own processes and of the Steam client, and the
# game's physical footprint (MB, the figure macOS's memory pressure counts) every 5 s.
sample() {
    local out=$1 n=0 game sys steam fp pid
    echo "time,game_rss_mb,wine_system_rss_mb,steam_rss_mb,game_footprint_mb" > "$out"
    while :; do
        # [.] keeps this awk program, and the pgreps below, from matching their own command lines.
        read -r game sys steam < <(ps -axo rss=,command= | awk '
            { c = tolower($0); kb = $1 }
            c ~ /(^|[^a-z])(awk|grep|pgrep|footprint) / { next }
            c ~ /winewrapper/ && c ~ /fallout4vr[.]exe/ { w += kb; next }
            c ~ /fallout4vr[.]exe/ { g += kb; next }
            c ~ /steam(webhelper|service|err)?\.exe|gameoverlayui/ { s += kb; next }
            c ~ /wineserver|services\.exe|winedevice\.exe|plugplay\.exe|explorer\.exe|rpcss\.exe|svchost\.exe|conhost\.exe/ { w += kb }
            END { printf "%d %d %d\n", g/1024, w/1024, s/1024 }')
        fp=""
        if (( n % 5 == 0 )); then
            # The game itself, not CrossOver's winewrapper.exe that started it (its command line names the game too).
            # awk reads all of ps's output: one that stopped early would leave ps a broken pipe, which pipefail and
            # set -e would turn into the end of this sampler.
            pid=$(ps -axo pid=,command= | awk 'tolower($0) ~ /fallout4vr[.]exe/ && tolower($0) !~ /winewrapper|awk|grep/ && !p { p = $1 } END { if (p) print p }' || true)
            [[ -n $pid ]] && fp=$(footprint -p "$pid" 2>/dev/null | awk '/phys_footprint:/ {v=$2; u=$3} END {if (u ~ /GB/) v*=1024; if (u ~ /KB/) v/=1024; if (v) printf "%d", v}')
        fi
        echo "$(date +%H:%M:%S),$game,$sys,$steam,$fp" >> "$out"
        n=$((n + 1)); sleep 1
    done
}

summarize() {
    local dir=$1
    {
        echo "run: $(basename "$dir")  backend: $backend  extra channels: ${channels:-none}  WINEDLLOVERRIDES=${overrides:-none}"
        awk -F, 'NR > 1 { if ($2 > g) g = $2; if ($2 + $3 > t) t = $2 + $3; if ($5 > f) f = $5 }
            END { printf "peak game RSS %d MB; peak game + Wine processes %d MB; peak game footprint %s MB\n", g, t, f ? f : "n/a" }' "$dir/memory.csv"
        echo "game seen in the process list: $(awk -F, 'NR > 1 && $2 > 0 {n++} END {print n + 0}' "$dir/memory.csv") s"
        echo "--- d3d11, dxgi, openvr and steam DLLs the game loaded"
        grep -iE 'loaddll.*(d3d11|dxgi|openvr|vrclient|steam_api|xaudio|x3daudio|msvcr110)' "$dir/wine.log" | sed 's/^[0-9. ]*:[0-9a-f]*:[0-9a-f]*://' | sort -u | head -40 || true
        if [[ -f $dir/klvr.log ]]; then
            local k="$dir/.klvr-lines"
            sed 's/^\[klvr [0-9.]* [0-9a-f]*\] //' "$dir/klvr.log" > "$k"
            echo "--- Airlock's OpenVR runtime (klvr.log, $(wc -l < "$k" | tr -d ' ') lines)"
            grep -E 'loaded from|IVRClientCore::(Init|Cleanup)' "$k" | head -8 || true
            echo "interfaces asked for: $(grep -o 'VR_GetGenericInterface([^)]*)' "$k" | sed 's/^VR_GetGenericInterface(//; s/)$//' | sort -u | tr '\n' ' ')"
            grep -v '\[openvr\] status' "$k" | grep -E 'NOT IMPLEMENTED|unknown version|= false|not served' | sort | uniq -c |
                sort -rn | head -40 || true
            grep -E 'host input:|HMD identity|application key' "$k" | head -10 || true
            if grep -q 'control file ' "$k"; then
                echo "control lines run: $(grep -c '^\[openvr\] control #' "$k" || true); not understood: $(grep -c '^\[openvr\] control #.*: error:' "$k" || true)"
                grep -E '^\[openvr\] control #.*: error:' "$k" | head -10 || true
            fi
            grep -E 'keyboard call:|SteamVR keyboard|ShowKeyboard' "$k" | head -16 || true
            grep -E 'Submit (left|right):' "$k" | head -6 || true
            echo "status lines: $(grep -c '\[openvr\] status' "$k" || true); the first and the last three:"
            { grep '\[openvr\] status' "$k" | head -1; grep '\[openvr\] status' "$k" | tail -3; } || true
            rm -f "$k"
        fi
        if [[ -f $dir/stopped.txt ]]; then cat "$dir/stopped.txt"; fi
        echo "--- err: and fixme: lines (top 20 by count)"
        grep -E ':(err|fixme):' "$dir/wine.log" | sed 's/^[0-9. ]*:[0-9a-f]*:[0-9a-f]*://' | sort | uniq -c | sort -rn | head -20 || true
        echo "--- last 30 lines"
        tail -30 "$dir/wine.log"
    } > "$dir/summary.txt"
    cat "$dir/summary.txt"
}

run() {
    # dir and sampler stay global: the EXIT trap runs after run() has returned.
    dir="$ROOT/sessions/f4vr-mac/$(date +%Y%m%d-%H%M%S)-$label"
    mkdir -p "$dir"
    sample "$dir/memory.csv" & sampler=$!
    # `|| true`: under set -e a sampler that has already ended would otherwise end the trap before the summary.
    trap 'kill $sampler 2>/dev/null || true; summarize "$dir"' EXIT
    local cx=(--bottle "$BOTTLE" --cx-log "$dir/wine.log")
    [[ -n $channels ]] && cx+=(--debugmsg "$channels")
    local env="$steam_env${overrides:+ WINEDLLOVERRIDES=$overrides}${gfx:+ CX_GRAPHICS_BACKEND=$gfx}${extra_env:+ $extra_env}"
    # Airlock's runtime logs into the run folder too (Z: is the Mac's /). CrossOver splits --env as a shell would, so a
    # backslash would be eaten and a space would split the value: the path keeps its forward slashes, which Windows
    # takes, and a run folder with a space gets no klvr.log.
    if [[ $dir != *" "* ]]; then env+=" KLVR_LOG_FILE=Z:$dir/klvr.log"; fi
    if [[ -n $control ]]; then
        [[ $dir != *" "* ]] || { echo "--control needs a run folder without spaces" >&2; exit 2; }
        : > "$dir/control.txt"
        env+=" KLVR_HOST_CONTROL=Z:$dir/control.txt"
        echo "control file: $dir/control.txt (tools/f4vr_mac_triage.sh control $dir <command>)"
    fi
    [[ -n ${env# } ]] && cx+=(--env "${env# }")
    echo "logging to $dir (Ctrl-C to end)"
    # The wrapper lives as long as Steam does, so the run follows the game's own process: up to 15 minutes for it to
    # appear (Steam's start-up and any first-run dialogs, such as the game's licence on its first launch), then until
    # it exits. The log keeps growing while Steam runs; summary.txt is cut when the game exits.
    "$CX/wine" "${cx[@]}" "$@" > "$dir/wrapper.log" 2>&1 &
    for _ in $(seq 900); do pgrep -qif 'fallout4vr\.exe' && break; sleep 1; done
    pgrep -qif 'fallout4vr\.exe' || echo "the game did not start within 15 minutes" >&2
    local alive=0
    while pgrep -qif 'fallout4vr\.exe'; do
        sleep 1; alive=$((alive + 1))
        if [[ -n $stop_after ]] && (( alive == stop_after )); then
            snapshot "$dir/window-${alive}s.png" || true
            echo "stopped by the script after the game had run ${alive} s (--stop-after)" > "$dir/stopped.txt"
            pkill -f 'Fallout4VR\.exe' || true
            sleep 5
            pkill -9 -f 'Fallout4VR\.exe' 2>/dev/null || true
            pkill -f 'winedbg' 2>/dev/null || true
        fi
    done
}

# A run folder given as a path or as "last" (the newest under sessions/f4vr-mac).
run_dir() {
    local d=${1:-}
    if [[ $d == last ]]; then
        d=$(ls -1d "$ROOT"/sessions/f4vr-mac/*/ 2>/dev/null | tail -1)
        d=${d%/}
    fi
    [[ -n $d && -d $d ]] || { echo "no run folder ${1:-(none given)}" >&2; exit 2; }
    echo "$d"
}

# Appends lines to a --control run's control file, journals each with the Mac's clock, and shows what the runtime
# logged for them (it reads the file every 20 ms; a line behind a wait shows nothing yet). Waits up to 2 s for the last.
control_lines() {
    local dir=$1 line first n i
    shift
    [[ -f $dir/control.txt ]] || { echo "$dir has no control.txt (a run started with --control)" >&2; exit 2; }
    first=$(( $(wc -l < "$dir/control.txt") + 1 ))
    for line in "$@"; do
        printf '%s\n' "$line" >> "$dir/control.txt"
        printf '%s\t%s\n' "$(date +%H:%M:%S)" "$line" >> "$dir/control-journal.txt"
    done
    n=$(wc -l < "$dir/control.txt" | tr -d ' ')
    for i in $(seq 20); do
        grep -q "control #$n, " "$dir/klvr.log" 2>/dev/null && break
        sleep 0.1
    done
    for ((i = first; i <= n; i++)); do
        grep -E "control #$i, " "$dir/klvr.log" 2>/dev/null | sed 's/^\[klvr [0-9.]* [0-9a-f]*\] \[openvr\] //' ||
            echo "line $i appended; nothing logged for it yet (behind a wait, or the game is not running)"
    done
}

# Peak memory per scene: each "mark scene <name>" the runtime ran (klvr.log, Wine's clock) starts a scene, which runs
# to the next one (or the end of memory.csv, the Mac's clock). The two clocks are tied by the control lines that ran
# as soon as they were written: the journal has the Mac's time each was written, klvr.log Wine's time it ran (the
# median offset of those within 3 s of each other). A run past midnight is not handled.
scenes() {
    local dir=$1
    [[ -f $dir/memory.csv && -f $dir/control-journal.txt && -f $dir/klvr.log ]] ||
        { echo "$dir needs memory.csv, control-journal.txt and klvr.log" >&2; exit 2; }
    python3 -I - "$dir" <<'PY'
import re, statistics, sys
d = sys.argv[1]
def secs(hms):
    h, m, s = (int(x) for x in hms.split(":"))
    return h * 3600 + m * 60 + s
journal = []
for line in open(f"{d}/control-journal.txt", errors="replace"):
    t, _, cmd = line.rstrip("\n").partition("\t")
    if not cmd.startswith("capture "):
        journal.append((secs(t), cmd))
ran = {}      # control line number -> (Wine time, text)
for line in open(f"{d}/klvr.log", errors="replace"):
    m = re.match(r"\[klvr ([0-9.]+) [0-9a-f]+\] \[openvr\] control #(\d+), frame \d+, t [0-9.]+ s: (.*)", line)
    if m and int(m.group(2)) not in ran:
        ran[int(m.group(2))] = (float(m.group(1)), m.group(3))
# The journal's k-th line is control line k (the file and the journal are written together, one line each).
offsets = [mac - ran[k + 1][0] for k, (mac, cmd) in enumerate(journal) if k + 1 in ran]
if not offsets:
    sys.exit("no control line both journaled and run")
med = statistics.median(offsets)
close = [o for o in offsets if abs(o - med) < 3]
off = statistics.median(close)
marks = sorted((w + off, txt[len("mark: scene "):]) for w, txt in ran.values() if txt.startswith("mark: scene "))
rows = []
for line in open(f"{d}/memory.csv"):
    f = line.strip().split(",")
    if f[0] == "time" or len(f) < 5:
        continue
    rows.append((secs(f[0]), int(f[1] or 0), int(f[1] or 0) + int(f[2] or 0), int(f[4]) if f[4] else 0, f[0]))
print(f"clock offset (Mac - Wine) {off:.1f} s from {len(close)} of {len(offsets)} control lines")
print(f"{'scene':<30} {'window':<19} {'rows':>5} {'peak game RSS':>14} {'peak game+Wine':>15} {'peak footprint':>15}")
for i, (start, name) in enumerate(marks):
    stop = marks[i + 1][0] if i + 1 < len(marks) else float("inf")
    sel = [r for r in rows if start <= r[0] < stop]
    if not sel:
        print(f"{name:<30} {'-':<19} {0:>5}")
        continue
    fp = max(r[3] for r in sel)
    print(f"{name:<30} {sel[0][4] + '-' + sel[-1][4]:<19} {len(sel):>5} {max(r[1] for r in sel):>11} MB "
          f"{max(r[2] for r in sel):>12} MB {(str(fp) + ' MB') if fp else 'n/a':>15}")
PY
}

steam_restart() {
    if pgrep -qf 'steam\.exe'; then
        echo "asking Steam in the bottle to quit"
        "$CX/wine" --bottle "$BOTTLE" "$STEAM_WIN" -shutdown > /dev/null 2>&1 || true
        for _ in $(seq 120); do pgrep -qf 'steam\.exe' || break; sleep 1; done
        pgrep -qf 'steam\.exe' && { echo "Steam is still running after 2 minutes" >&2; exit 1; }
    fi
    for _ in $(seq 60); do pgrep -qf 'wineserver' || break; sleep 1; done
    pgrep -qf wineserver && echo "the bottle's wineserver is still up; starting Steam anyway"
    local log
    log="$(steam_dir)/logs/connection_log.txt"
    local before=0
    [[ -f $log ]] && before=$(wc -l < "$log")
    echo "starting Steam (-silent, no logging)"
    perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' "$CX/wine" --bottle "$BOTTLE" "$STEAM_WIN" -silent < /dev/null > /dev/null 2>&1 &
    disown || true
    for _ in $(seq 180); do
        if [[ -f $log ]] && tail -n +$((before + 1)) "$log" | grep -q 'Logged On'; then
            echo "Steam is signed in: $(tail -n +$((before + 1)) "$log" | grep 'Logged On' | tail -1)"
            return 0
        fi
        sleep 1
    done
    echo "Steam did not log on within 3 minutes (see $log)" >&2
    exit 1
}

# Everything runs from main, called on the file's last line: bash reads a script as it goes, so a script edited while
# a run is in progress would otherwise go on reading the edited file once the run returns.
main() {
case $mode in
    check) check ;;
    steam)
        if pgrep -qf 'steam\.exe'; then
            echo "Steam is running: quit it from its menu first, so it (and the game) start with this run's logging." >&2
            exit 1
        fi
        run "$STEAM_WIN" -applaunch "$APP" ;;
    direct)
        dir=$(game_dir) || { echo "Fallout 4 VR is not installed in the bottle." >&2; exit 1; }
        pgrep -qf 'steam\.exe' || { echo "Start Steam in the bottle first (signed in)." >&2; exit 1; }
        bottle_log_warning
        run --workdir "$dir" "$dir/Fallout4VR.exe" ;;
    summarize) [[ -d ${2:-} ]] || { echo "summarize needs a run folder" >&2; exit 2; }; summarize "$2" ;;
    steam-restart) steam_restart ;;
    control)
        d=$(run_dir "${2:-}")
        shift 2 || true
        [[ $# -gt 0 ]] || { echo "control <run|last> <command...>, or - to read lines from stdin" >&2; exit 2; }
        if [[ $* == - ]]; then
            lines=()
            while IFS= read -r l; do [[ -n $l ]] && lines+=("$l"); done
            [[ ${#lines[@]} -gt 0 ]] && control_lines "$d" "${lines[@]}"
        else
            control_lines "$d" "$*"
        fi ;;
    capture)
        d=$(run_dir "${2:-}")
        name=${3:-$(date +%H%M%S)}
        if snapshot "$d/$name.jpg"; then printf '%s\tcapture %s.jpg\n' "$(date +%H:%M:%S)" "$name" >> "$d/control-journal.txt"; fi ;;
    scenes) scenes "$(run_dir "${2:-}")" ;;
    runtime)
        case ${2:-status} in
            status) runtime_status ;;
            airlock) runtime_airlock "${3:-}" ;;
            steamvr) runtime_steamvr ;;
            *) echo "runtime: status, airlock [DLL] or steamvr" >&2; exit 2 ;;
        esac ;;
    *) echo "modes: check, steam, direct, summarize <run folder>, runtime [status|airlock [DLL]|steamvr], steam-restart," \
            "control <run|last> <command...>, capture <run|last> [name], scenes <run|last>" >&2; exit 2 ;;
esac
}
main "$@"; exit
