#!/bin/bash
# run_hand_tests.sh: build and run every hand-related host suite, the way each test's header (or, where it has none,
# the way they have been run since Build 90) says, and print PASS, FAIL or SKIP per suite. Exits 1 on any failure.
#
#   tools/run_hand_tests.sh            everything
#   tools/run_hand_tests.sh -k pew     only suites whose name contains "pew" (and the suites they read: a selected
#                                      suite that reads another's output runs that one too); none matching is exit 2
#
# Airlock (Build 99). klepton/Makefile is kit-pinned, so the suites cannot get make targets without a kit rebuild; this
# runner is the unpinned home for them. Swift suites build into klepton/build/handtests (HANDTESTS_BUILD overrides it);
# the OpenVR shim's suites build where its own Makefile puts them. Suites that read Valve's reference hands get
# runtime/openvr/src/generated/klvr_hand_ref.inc; suites that write traces get a fresh folder under the build folder.
# hand_parity builds its trajectories against the frozen Build 98 sources (set PARITY_BASE to use another Git revision) and the current ones and needs
# them to match bit for bit: the reference is the hand behaviour the current code must reproduce, so it moves only with a
# deliberate change of that behaviour. Its catch variant (Build 100) is packaged alyx with the catch assist switched off,
# which must match too, and checks in the same run that with the assist on only the grip of a hold a catch window pressed
# differs, and the pose path only during such a hold or within 0.3 s of it (catch_assist is the catch assist's own
# suite). Five suites read Half-Life: Alyx's own actions.json (ALYX_ACTIONS); without the
# file each is reported as skipped, not failed. The shim needs Khronos Vulkan headers (VULKAN_INCLUDE; MoltenVK's are
# found when present).
# Environment: HANDTESTS_BUILD, ALYX_ACTIONS, PARITY_BASE, VULKAN_INCLUDE, JOBS.
#
# Not here, because they are evidence comparisons rather than standalone suites: pew_relative_rearm and
# pew_support_intent need a historical recognizer renamed BaselinePewPew, pew_pose_separation the wrappers its
# regression94 runner extracts, support_stick_exclusion a frozen Build 85 mapper, support_observation_normalization a
# test-only extension appended to the production file; hand_movement_readiness and hand_observation_transport link the
# runtime's C transports. pew_trace_replay is built but needs a recorded trace and its build identity to run.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
K="$ROOT/klepton"
S="$K/visionos/Sources"
T="$K/tests"
O="$K/runtime/openvr"
B="${HANDTESTS_BUILD:-$K/build/handtests}"
REF="$O/src/generated/klvr_hand_ref.inc"
ALYX_ACTIONS="${ALYX_ACTIONS:-}"
PARITY_BASE="${PARITY_BASE:-}"
PARITY_LABEL="${PARITY_BASE:-Build 98}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
FILTER=""
[ "${1:-}" = "-k" ] && FILTER="${2:-}"

rm -rf "$B/out" "$B/log"
mkdir -p "$B/bin" "$B/log" "$B/out" "$B/src"

SMALL=("$S/KleptonHandJoints.swift" "$S/KleptonHandGestures.swift" "$S/KleptonPewPew.swift" "$S/KleptonPewRearm.swift")
WIDE=("${SMALL[@]}" "$S/KleptonPewTrace.swift" "$S/KleptonPewTraceCapture.swift" "$S/KleptonPewTraceConfiguration.swift"
      "$S/KleptonPewDiagnostics.swift" "$S/KleptonPewSequenceDiagnostics.swift" "$S/KleptonFireDeliveryPolicy.swift"
      "$S/KleptonHandPoseFilter.swift")
TELEPORT=("${SMALL[@]}" "$S/KleptonHandPoseFilter.swift" "$S/KleptonTeleportGesture.swift" "$S/KleptonTeleportIntent.swift"
          "$S/KleptonTeleportInputOwnership.swift" "$S/KleptonTeleportDiagnostics.swift" "$S/KleptonTeleportAim.swift")
HAND=("${SMALL[@]}" "$S/KleptonHandPoseFilter.swift" "$S/KleptonFireDeliveryPolicy.swift" "$S/KleptonGripDiagnostics.swift"
      "$S/KleptonHandCapture.swift" "$S/KleptonTeleportGesture.swift" "$S/KleptonTeleportIntent.swift"
      "$S/KleptonTeleportAim.swift")
PROFILE=("${SMALL[@]}" "$S/KleptonFireDeliveryPolicy.swift" "$S/KleptonHandPoseFilter.swift"
         "$ROOT/launcher/App/AlyxLauncher/HandsProfiles.generated.swift")
SWIFTC=(xcrun swiftc -O -parse-as-library -D KL_PEW_SUPPORT_TESTING)

PASSED=0; FAILED=0; SKIPPED=0; FAILS=""
selected() { [ -z "$FILTER" ] || case "$1" in *"$FILTER"*) return 0;; *) return 1;; esac; }
any_selected() { local n; for n in "$@"; do selected "$n" && return 0; done; return 1; }
# The shim's suites, and which suites read what another one writes. A producer runs (and reports) whenever a selected
# suite reads its output, because $B/out is emptied at the start of every run.
BINDINGS=(test_hand_bindings "test_hand_bindings[alyx]" "test_hand_bindings[_default-shooter]" test_hand_bindings_rows)
SHIM_SUITES=(openvr_test_shim test_hand_actions teleport_engine_feedback "${BINDINGS[@]}")
needed() {
    selected "$1" && return 0
    case "$1" in
        hand_gestures) any_selected "${BINDINGS[@]}";;
        hand_profile) any_selected scorecard_formats "test_hand_bindings[alyx]" "test_hand_bindings[_default-shooter]";;
        hand_capture) selected hand_trace_replay;;
        *) return 1;;
    esac
}
result() { # name status detail
    printf "%-32s %-5s %s\n" "$1" "$2" "$3"
    case "$2" in
        PASS) PASSED=$((PASSED + 1));;
        SKIP) SKIPPED=$((SKIPPED + 1));;
        *) FAILED=$((FAILED + 1)); FAILS="$FAILS $1";;
    esac
}
last() { grep -v '^\[openvr\]' "$1" | grep -v '^ *$' | tail -1 | cut -c1-150; }

# ---- build: every Swift binary, JOBS at a time ------------------------------------------------------------------------
PENDING=0
compile() { # name flags... -- sources...
    local name="$1"; shift
    needed "$name" || return 0
    ( "$@" -o "$B/bin/$name" > "$B/log/$name.build.log" 2>&1; echo $? > "$B/log/$name.build.status" ) &
    PENDING=$((PENDING + 1))
    if [ "$PENDING" -ge "$JOBS" ]; then wait; PENDING=0; fi
}
built() { [ -f "$B/log/$1.build.status" ] && [ "$(cat "$B/log/$1.build.status")" = 0 ]; }

# The suites whose headers say how: the throw assist and flick probe compile only their regions of
# KleptonHandGestures.swift (kept self-contained), the aim hold compiles as main.swift beside the pose filter.
mkdir -p "$B/src/ta" "$B/src/fp" "$B/src/aim"
{ echo 'import Foundation; import simd'; sed -n '/Throw release assist (begin)/,/Throw release assist (end)/p' "$S/KleptonHandGestures.swift"; } > "$B/src/ta/assist.swift"
cp "$T/throw_assist_tests.swift" "$B/src/ta/main.swift"
{ echo 'import Foundation; import simd'; sed -n '/Flick probe (begin)/,/Flick probe (end)/p' "$S/KleptonHandGestures.swift"; } > "$B/src/fp/probe.swift"
cp "$T/flick_probe_tests.swift" "$B/src/fp/main.swift"
cp "$T/aim_hold_tests.swift" "$B/src/aim/main.swift"
compile throw_assist_tests xcrun swiftc -O "$B/src/ta/assist.swift" "$B/src/ta/main.swift"
compile flick_probe_tests xcrun swiftc -O "$B/src/fp/probe.swift" "$B/src/fp/main.swift"
compile aim_hold_tests xcrun swiftc -O "$S/KleptonHandPoseFilter.swift" "$B/src/aim/main.swift"
# pew_pew as it has always been built (no -parse-as-library).
compile pew_pew xcrun swiftc -O -D KL_PEW_SUPPORT_TESTING "$S/KleptonPewPew.swift" "$S/KleptonPewRearm.swift" \
    "$S/KleptonHandGestures.swift" "$S/KleptonHandJoints.swift" "$T/pew_pew.swift"
# The rest with the production sources each needs (the small set, or the set with traces and diagnostics).
for t in hand_gestures hand_curl_trigger pew_observation_timing pew_partial_geometry pew_reference_geometry; do
    compile "$t" "${SWIFTC[@]}" "${SMALL[@]}" "$T/$t.swift"
done
for t in hand_pose_filter pew_diagnostics pew_sequence_confidence pew_sequence_diagnostics pew_support_geometry pew_trace \
         pew_trace_accepted_operation pew_trace_capture pew_trace_configuration pew_trace_orientations pew_trace_v2 \
         pew_trace_replay; do
    compile "$t" "${SWIFTC[@]}" "${WIDE[@]}" "$T/$t.swift"
done
for t in teleport_carry teleport_diagnostics teleport_input_ownership teleport_observation_timing; do
    compile "$t" "${SWIFTC[@]}" "${TELEPORT[@]}" "$T/$t.swift"
done
# Today's teleport caller qualifies an established aim (allowCarrying), which this suite calls CONTINUOUS_POSTURE.
compile teleport_posture_continuity "${SWIFTC[@]}" -D CONTINUOUS_POSTURE "${TELEPORT[@]}" "$T/teleport_posture_continuity.swift"
for t in hand_grip_release hand_grip_cache hand_motion_duplicates hand_stream_stress hand_trigger_diagnostics \
         grip_diagnostics hand_teleport_intent point_teleport_gesture point_teleport_aim slide_pinch_arbitration \
         hand_capture hand_trace_replay; do
    compile "$t" "${SWIFTC[@]}" "${HAND[@]}" "$T/$t.swift"
done
compile hand_profile "${SWIFTC[@]}" -D KL_ALYX_LAUNCHER "${PROFILE[@]}" "$T/hand_profile.swift"
compile catch_assist "${SWIFTC[@]}" -D KL_ALYX_LAUNCHER "${PROFILE[@]}" "$T/catch_assist.swift"
# Parity: the pre-M0 commit's mapper, filter and assists against today's, three ways.
PARITY_OK=1
if selected hand_parity; then
    legacy="$T/fixtures/hand-parity-build98"
    if [ -n "$PARITY_BASE" ]; then
        legacy="$B/src/legacy"
        mkdir -p "$legacy"
        for f in KleptonHandJoints.swift KleptonHandGestures.swift KleptonHandPoseFilter.swift; do
            git -C "$ROOT" show "$PARITY_BASE:klepton/visionos/Sources/$f" > "$legacy/$f" || PARITY_OK=0
        done
    fi
    if [ "$PARITY_OK" = 1 ]; then
        L=("$legacy/KleptonHandJoints.swift" "$legacy/KleptonHandGestures.swift" "$legacy/KleptonHandPoseFilter.swift")
        C=("$S/KleptonHandJoints.swift" "$S/KleptonHandGestures.swift" "$S/KleptonHandPoseFilter.swift")
        compile hand_parity_legacy xcrun swiftc -O -parse-as-library "${L[@]}" "$T/hand_parity.swift"
        compile hand_parity_defaults xcrun swiftc -O -parse-as-library "${C[@]}" "$T/hand_parity.swift"
        compile hand_parity_profile xcrun swiftc -O -parse-as-library -D HAND_PARITY_PROFILE "${C[@]}" "$T/hand_parity.swift"
        compile hand_parity_generated xcrun swiftc -O -parse-as-library -D HAND_PARITY_PROFILE -D HAND_PARITY_GENERATED \
            -D KL_ALYX_LAUNCHER "${C[@]}" "$ROOT/launcher/App/AlyxLauncher/HandsProfiles.generated.swift" "$T/hand_parity.swift"
        compile hand_parity_catch xcrun swiftc -O -parse-as-library -D HAND_PARITY_PROFILE -D HAND_PARITY_GENERATED \
            -D HAND_PARITY_CATCH -D KL_ALYX_LAUNCHER "${C[@]}" "$ROOT/launcher/App/AlyxLauncher/HandsProfiles.generated.swift" \
            "$T/hand_parity.swift"
    fi
fi
wait

# ---- the OpenVR shim: its own Makefile and build folder --------------------------------------------------------------
VK=""
MAIN_TREE="$(git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
for d in "${VULKAN_INCLUDE:-}" "$K/vendor-moltenvk/out/include" "${MAIN_TREE:+$MAIN_TREE/klepton/vendor-moltenvk/out/include}" \
         /opt/homebrew/include /usr/local/include /usr/include; do
    if [ -n "$d" ] && [ -f "$d/vulkan/vulkan.h" ]; then VK="$d"; break; fi
done
SHIM_OK=0
if any_selected "${SHIM_SUITES[@]}" openvr_build; then
    if [ -z "$VK" ]; then
        result openvr_build FAIL "no Khronos Vulkan headers found; set VULKAN_INCLUDE=<Vulkan-Headers>/include"
    elif make -C "$O" VULKAN_INCLUDE="$VK" build/test_shim build/test_hand_bindings build/test_hand_actions \
            > "$B/log/openvr.build.log" 2>&1; then
        SHIM_OK=1
    else
        result openvr_build FAIL "see $B/log/openvr.build.log"
    fi
fi
# teleport_engine_feedback drives the shim's native teleport routing through its own bridge.
if selected teleport_engine_feedback && [ "$SHIM_OK" = 1 ]; then
    c++ -std=c++17 -O2 -DENGINE_ACK -DVR_API_EXPORT -I"$O/src" -I"$O/platform" -idirafter "$O/third_party/openvr" \
        -c "$T/teleport_feedback_bridge.cpp" -o "$B/bin/teleport_feedback_bridge.o" > "$B/log/teleport_engine_feedback.build.log" 2>&1 \
    && xcrun swiftc -O -parse-as-library -D ENGINE_ACK "$S/KleptonTeleportIntent.swift" "$S/KleptonMovementFeedback.swift" \
        "$S/KleptonGesturePreview.swift" "$S/KleptonRoomState.swift" "$S/KleptonRoomArea.swift" \
        "$T/teleport_engine_feedback.swift" "$B/bin/teleport_feedback_bridge.o" -L"$O/build" -lklvr_openvr_null \
        -Xlinker -rpath -Xlinker "$O/build" -lc++ -o "$B/bin/teleport_engine_feedback" >> "$B/log/teleport_engine_feedback.build.log" 2>&1
    echo $? > "$B/log/teleport_engine_feedback.build.status"
fi

# ---- run ---------------------------------------------------------------------------------------------------------------
run() { # name args...  (PASS needs exit 0 and no line starting with FAIL)
    local name="$1"; shift
    needed "$name" || return 0
    if ! built "$name"; then result "$name" FAIL "does not build: $(grep -m1 'error:' "$B/log/$name.build.log" | cut -c1-120)"; return; fi
    (cd "$B/out" && "$B/bin/$name" "$@") > "$B/log/$name.run.log" 2>&1
    local rc=$?
    if [ $rc -eq 0 ] && ! grep -q '^FAIL' "$B/log/$name.run.log"; then result "$name" PASS "$(last "$B/log/$name.run.log")"
    else result "$name" FAIL "exit $rc: $(grep -m1 '^FAIL' "$B/log/$name.run.log" || last "$B/log/$name.run.log")"; fi
}
fresh() { rm -rf "$B/out/$1"; mkdir -p "$B/out/$1"; echo "$B/out/$1"; }

echo "Hand suites ($(cd "$ROOT" && git rev-parse --short HEAD 2>/dev/null)$(cd "$ROOT" && git diff --quiet 2>/dev/null || echo ', with uncommitted changes')); logs in $B/log"
run hand_gestures "$(fresh hand_gestures)/gesture-rows.tsv"
run hand_curl_trigger
run hand_pose_filter
run aim_hold_tests
run throw_assist_tests
run flick_probe_tests
run pew_pew
run pew_observation_timing
run pew_partial_geometry "$REF"
run pew_reference_geometry "$REF"
run pew_support_geometry "$REF"
run pew_diagnostics
run pew_sequence_confidence
run pew_sequence_diagnostics
run pew_trace "$REF" "$(fresh pew_trace)"
run pew_trace_orientations "$REF" "$(fresh pew_trace_orientations)"
run pew_trace_capture "$(fresh pew_trace_capture)"
run pew_trace_accepted_operation "$(fresh pew_trace_accepted_operation)"
run pew_trace_configuration
run pew_trace_v2
if selected pew_trace_replay; then
    if built pew_trace_replay; then result pew_trace_replay PASS "builds (replays a recorded trace with its build identity; none here)"
    else result pew_trace_replay FAIL "does not build"; fi
fi
run teleport_carry
run teleport_diagnostics
run teleport_input_ownership
run teleport_observation_timing
run teleport_posture_continuity
if selected teleport_engine_feedback; then
    if [ ! -f "$ALYX_ACTIONS" ]; then result teleport_engine_feedback SKIP "no Alyx actions.json at ALYX_ACTIONS"
    elif [ "$SHIM_OK" != 1 ]; then result teleport_engine_feedback FAIL "the shim did not build"
    else run teleport_engine_feedback "$ALYX_ACTIONS"; fi
fi
run hand_grip_release
run hand_grip_cache
run hand_motion_duplicates
run hand_stream_stress
run hand_trigger_diagnostics
run grip_diagnostics
run hand_teleport_intent
run point_teleport_gesture
run point_teleport_aim
run slide_pinch_arbitration "$REF"
run hand_capture "$(fresh hand_capture)"
if selected hand_trace_replay; then
    # The synthetic capture hand_capture just wrote, replayed through the basic mapper.
    CAPTURE="$(find "$B/out/hand_capture" -name '*.jsonl' 2>/dev/null | head -1)"
    if [ -n "$CAPTURE" ]; then run hand_trace_replay "$CAPTURE"; else result hand_trace_replay FAIL "hand_capture wrote no trace"; fi
fi
run hand_profile "$ROOT/packages" "$(fresh hand_profile)"
run catch_assist
if selected hand_parity; then
    if [ "$PARITY_OK" != 1 ]; then result hand_parity FAIL "cannot read $PARITY_BASE's sources (PARITY_BASE)"
    else
        ok=1; detail=""
        for v in legacy defaults profile generated catch; do
            if ! built "hand_parity_$v"; then ok=0; detail="hand_parity_$v does not build"; break; fi
            "$B/bin/hand_parity_$v" "$B/out/parity-$v.txt" > "$B/log/hand_parity_$v.run.log" 2>&1 || {
                ok=0; detail="hand_parity_$v failed: $(grep -m1 '^FAIL' "$B/log/hand_parity_$v.run.log" | cut -c1-120)"; break; }
        done
        if [ "$ok" = 1 ]; then
            for v in defaults profile generated catch; do
                if ! cmp -s "$B/out/parity-legacy.txt" "$B/out/parity-$v.txt"; then
                    ok=0; detail="$v differs from $PARITY_LABEL at: $(cmp "$B/out/parity-legacy.txt" "$B/out/parity-$v.txt" | head -1)"; break
                fi
            done
        fi
        if [ "$ok" = 1 ]; then
            result hand_parity PASS "$(wc -l < "$B/out/parity-legacy.txt" | tr -d ' ') output lines identical to $PARITY_LABEL (defaults, .alyx, packaged alyx, alyx with the catch assist off); with it on, $(grep -m1 '^catch assist on, 200' "$B/log/hand_parity_catch.run.log" | sed 's/^catch assist on, //' | cut -c1-300)"
        else result hand_parity FAIL "$detail"; fi
    fi
fi

# The profiles' generator is current, and the scorecard reads what the app logs (the fixture hand_profile wrote).
if selected gen_hands_profiles; then
    # Also: a profile based on alyx that leaves match to its base would take every Alyx session; the generator refuses.
    DUP="$B/out/gen_dup"; rm -rf "$DUP"; mkdir -p "$DUP/_alyx-experiment"
    for f in "$ROOT"/packages/*/hands.json; do d="$DUP/$(basename "$(dirname "$f")")"; mkdir -p "$d"; cp "$f" "$d/"; done
    printf '{"schema": 1, "id": "_alyx-experiment", "rev": 1, "base": "alyx"}\n' > "$DUP/_alyx-experiment/hands.json"
    python3 "$ROOT/tools/gen_hands_profiles.py" --packages "$DUP" --list > "$B/log/gen_hands_profiles.dup.log" 2>&1; dup=$?
    if python3 "$ROOT/tools/gen_hands_profiles.py" --check > "$B/log/gen_hands_profiles.run.log" 2>&1 \
       && [ $dup -eq 2 ] && grep -q 'both claim Steam app 546560' "$B/log/gen_hands_profiles.dup.log"; then
        result gen_hands_profiles PASS "$(last "$B/log/gen_hands_profiles.run.log"); two profiles for one game refused"
    elif [ $dup -ne 2 ]; then result gen_hands_profiles FAIL "two profiles claiming Steam app 546560 were not refused"
    else result gen_hands_profiles FAIL "$(last "$B/log/gen_hands_profiles.run.log")"; fi
fi
if selected scorecard_formats; then
    FX="$B/out/hand_profile"
    if [ ! -f "$FX/klepton-boot.log" ]; then result scorecard_formats FAIL "hand_profile wrote no fixture"
    else
        mkdir -p "$FX/a" "$FX/b" "$FX/c" "$FX/d" "$FX/e" "$FX/f"; cp "$FX/klepton-boot.log" "$FX/console.log" "$FX/a/"
        cp "$FX/klepton-boot.log" "$FX/e/"; cp "$FX/catch-off.log" "$FX/f/klepton-boot.log"
        cp "$FX/other-profile.log" "$FX/b/klepton-boot.log"; cp "$FX/fire-off.log" "$FX/c/klepton-boot.log"
        cp "$FX/no-helpers.log" "$FX/d/klepton-boot.log"
        SC="$B/log/scorecard_formats.run.log"
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" > "$SC" 2>&1; rc=$?
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/b" >> "$SC" 2>&1; refused=$?
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/b" --allow-profile-mismatch >> "$SC" 2>&1; allowed=$?
        # The same profile hash with the Fire switch off, or without the launcher's helpers, is not the same session.
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/c" >> "$SC" 2>&1; fireoff=$?
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/d" >> "$SC" 2>&1; nohelpers=$?
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/e" >> "$SC" 2>&1; same=$?
        # The catch assist switched off (airlock.catchAssist false) is another set-up too; the [catch] lines and the
        # console's pulls and catches are joined on the boot log's clock.
        python3 "$ROOT/tools/session_scorecard.py" "$FX/a" --baseline "$FX/f" >> "$SC" 2>&1; catchoff=$?
        # The console's pulls and catches on the boot log's clock, against when the fixture says they happened (a game
        # clock off the whole second, a 0.4 s hitch): every one within 0.05 s.
        PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/tools" "$FX" >> "$SC" 2>&1 <<'PY'; placed=$?
import datetime, sys
sys.path.insert(0, sys.argv[1])
import session_scorecard as sc
walls = sc.console_walls(open(sys.argv[2] + "/console.log").read(), 2026)
base, worst = datetime.datetime(2026, 10, 21, 12), 0.0
for line in open(sys.argv[2] + "/catch-truth.txt"):
    event, at = line.split()
    worst = max(worst, min(abs((w - base).total_seconds() - float(at)) for w in walls.get(event, [base])))
print(f"placed KLPLAY events within {worst:.3f} s of the fixture's moments")
sys.exit(0 if worst <= 0.05 else 1)
PY
        if [ $rc -eq 0 ] && [ $refused -eq 2 ] && [ $allowed -eq 0 ] && [ $fireoff -eq 2 ] && [ $nohelpers -eq 2 ] && [ $same -eq 0 ] \
           && [ $catchoff -eq 2 ] && [ $placed -eq 0 ] && grep -q 'catch assist: on vs off' "$SC" \
           && grep -q 'caught 60% \[74%\]; catch assist: 4 windows, the looser grip in 2 |' "$SC" \
           && grep -q '4 windows (2 after fist locks, 2 after pinch locks) for 5 pulls' "$SC" \
           && grep -q '1 of 1 with an assisted grip, 1 of 1 with a stock grip, 0 of 1 with no grip in the window, 1 of 2 with no window. Catches within 0.15 s of an assisted press: 1 of 2' "$SC" \
           && grep -q 'Held under 0.15 s: 1; more than 0.2 s ahead of the stock press: 1.' "$SC" \
           && grep -q 'False-grab proxies (judge the catch assist on these beside the catch rate): 1 of 4 windows had no pull near them; 1 of 2 assisted presses were early' "$SC" \
           && grep -q 'Near misses (short locks let go with no window): 1 (1 too slow' "$SC" \
           && grep -q 'toward the head median 0.30, up median 0.60' "$SC" \
           && grep -q 'Hands profile: \*\*alyx\*\* rev 2' "$SC" \
           && grep -q '^| Trigger | 2 |' "$SC" \
           && grep -q 'False-press proxies: 1 of 5 presses were shorter than 60 ms, 2 started within 150 ms' "$SC" \
           && grep -q 'refusing to compare' "$SC" && grep -q '(gun curl: on vs off)' "$SC" \
           && grep -q 'Same hands set-up: alyx' "$SC"; then
            result scorecard_formats PASS "profile header, per-component section, false-press proxies, [catch] windows and near misses against pulls and catches (placed within 0.05 s across a hitch, each catch credited once), false-grab proxies; other profile, Fire off, no helpers, catch off refused"
        else result scorecard_formats FAIL "exit $rc/$refused/$allowed/$fireoff/$nohelpers/$same/$catchoff/$placed; see $SC"; fi
    fi
fi

# The launcher build's Swift, typechecked as the app compiles it (KL_ALYX_LAUNCHER and KL_HANDS_ONLY, the launcher's
# screens and its two packages) and as the standalone preview does; `make swiftcheck` covers the build without them.
if selected launcher_typecheck; then
    M="$B/modules"; rm -rf "$M"; mkdir -p "$M/csteam"
    printf 'module CSteamSupport {\n    header "%s"\n    export *\n}\n' "$ROOT/launcher/Sources/CSteamSupport/include/steam_support.h" > "$M/csteam/module.modulemap"
    X=(xcrun -sdk xros swiftc -target arm64-apple-xros26.0)
    LOG="$B/log/launcher_typecheck.run.log"
    if "${X[@]}" -emit-module -module-name SteamLauncherKit -I "$M/csteam" $(find "$ROOT/launcher/Sources/SteamLauncherKit" -name '*.swift') \
           -emit-module-path "$M/SteamLauncherKit.swiftmodule" > "$LOG" 2>&1 \
       && "${X[@]}" -emit-module -module-name GloveboxReports $(find "$ROOT/diagnostics/Sources/GloveboxReports" -name '*.swift') \
           -emit-module-path "$M/GloveboxReports.swiftmodule" >> "$LOG" 2>&1 \
       && (cd "$K" && "${X[@]}" -typecheck -D KL_ALYX_LAUNCHER -D KL_HANDS_ONLY -I "$M" -I "$M/csteam" \
           -import-objc-header visionos/Sources/Klepton-Bridging-Header.h -Iruntime -Iruntime/jni -Iruntime/libc -Iruntime/gfx \
           -Iruntime/xr -Iruntime/media -Iruntime/guest -Iruntime/diag -Iruntime/linux visionos/Sources/*.swift \
           $(ls "$ROOT"/launcher/App/AlyxLauncher/*.swift | grep -v AlyxLauncherApp.swift)) >> "$LOG" 2>&1 \
       && "${X[@]}" -typecheck -I "$M" -I "$M/csteam" "$ROOT"/launcher/App/AlyxLauncher/*.swift >> "$LOG" 2>&1 \
       && ! grep -qE '^[^ ].*error:' "$LOG"; then
        result launcher_typecheck PASS "the launcher build and the standalone preview typecheck for visionOS"
    else result launcher_typecheck FAIL "$(grep -m1 -E '^[^ ].*error:' "$LOG" | cut -c1-140)"; fi
fi

if [ "$SHIM_OK" = 1 ]; then
    if selected openvr_test_shim; then
        # `make test`, as the README says: from tests/, where the fixtures are.
        if make -C "$O" VULKAN_INCLUDE="$VK" test > "$B/log/openvr_test_shim.run.log" 2>&1 \
           && grep -q ' 0 failed' "$B/log/openvr_test_shim.run.log"; then
            result openvr_test_shim PASS "$(grep -E 'passed, [0-9]+ failed' "$B/log/openvr_test_shim.run.log" | tail -1)"
        else result openvr_test_shim FAIL "$(grep -E 'passed|FAIL' "$B/log/openvr_test_shim.run.log" | tail -1)"; fi
    fi
    shim_run() { # name binary args...  (SHIM_WANT: an extended regex some line of the output must also match)
        local name="$1" bin="$2"; shift 2
        selected "$name" || return 0
        "$O/build/$bin" "$@" > "$B/log/$name.run.log" 2>&1
        local rc=$?
        if [ $rc -ne 0 ]; then result "$name" FAIL "exit $rc: $(grep -m1 -E '^FAIL|Missing action' "$B/log/$name.run.log")"
        elif [ -n "${SHIM_WANT:-}" ] && ! grep -qE "$SHIM_WANT" "$B/log/$name.run.log"; then
            result "$name" FAIL "no output line matches '$SHIM_WANT'"
        else result "$name" PASS "$(grep -E 'checks passed' "$B/log/$name.run.log" | tail -1)"; fi
    }
    ROWS="$B/out/hand_gestures/gesture-rows.tsv"
    if [ ! -f "$ALYX_ACTIONS" ]; then
        for n in "${BINDINGS[@]}" test_hand_actions; do
            selected "$n" && result "$n" SKIP "no Alyx actions.json at ALYX_ACTIONS"
        done
    else
        shim_run test_hand_actions test_hand_actions "$ALYX_ACTIONS"
        if [ ! -f "$ROWS" ]; then
            for n in "${BINDINGS[@]}"; do selected "$n" && result "$n" FAIL "hand_gestures wrote no rows"; done
        else
            shim_run test_hand_bindings test_hand_bindings "$ALYX_ACTIONS" "$ROWS"
            if selected test_hand_bindings_rows; then
                if [ "$(grep -c . "$ROWS")" = 20 ]; then result test_hand_bindings_rows PASS "hand_gestures wrote 20 rows"
                else result test_hand_bindings_rows FAIL "hand_gestures wrote $(grep -c . "$ROWS") rows, not 20"; fi
            fi
            # Each profile with its own gun-curl row (hand_profile writes it): the generic shooter's must reach what the
            # weapon hand's trigger pinch reaches (it is the trigger), Alyx's must ride the optical-fire bits.
            for id in alyx _default-shooter; do
                name="test_hand_bindings[$id]"; selected "$name" || continue
                GUN="$B/out/hand_profile/guncurl-$id.tsv"
                if [ ! -f "$GUN" ]; then result "$name" FAIL "hand_profile wrote no gun-curl row for $id"; continue; fi
                python3 "$ROOT/tools/gen_hands_profiles.py" --json "$id" > "$B/out/profile-$id.json" 2>/dev/null
                case "$id" in
                    alyx) want='^guncurl R rides the optical-fire bits';;
                    *) want='^guncurl R -> .*/actions/weapon/in/Fire.*the same as the trigger pinch';;
                esac
                SHIM_WANT="$want" shim_run "$name" test_hand_bindings "$ALYX_ACTIONS" "$ROWS" - "$B/out/profile-$id.json" "$GUN"
            done
        fi
    fi
fi

if [ $((PASSED + FAILED + SKIPPED)) -eq 0 ]; then echo "no suite matches -k '$FILTER'"; exit 2; fi
echo "$PASSED passed, $FAILED failed, $SKIPPED skipped"
[ -n "$FAILS" ] && echo "failed:$FAILS"
[ "$FAILED" -eq 0 ]
