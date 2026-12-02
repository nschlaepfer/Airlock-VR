// Host checks for KleptonHandsProfile and what reads it (visionos/Sources/KleptonHandGestures.swift), Airlock Build 99.
// Arguments: the packages/ folder, and optionally a folder to write a boot-log fixture into (the [hands] profile and
// summary lines exactly as the app logs them, which tools/run_hand_tests.sh feeds to the scorecard). Compile with the
// generated profiles and KL_ALYX_LAUNCHER, from klepton/:
//   xcrun swiftc -O -parse-as-library -D KL_ALYX_LAUNCHER -D KL_PEW_SUPPORT_TESTING visionos/Sources/KleptonHandJoints.swift \
//     visionos/Sources/KleptonHandGestures.swift visionos/Sources/KleptonPewPew.swift visionos/Sources/KleptonPewRearm.swift \
//     visionos/Sources/KleptonFireDeliveryPolicy.swift visionos/Sources/KleptonHandPoseFilter.swift \
//     ../launcher/App/AlyxLauncher/HandsProfiles.generated.swift tests/hand_profile.swift -o build/hp && build/hp ../packages
// Scripted geometry; the gun posture is pew_pew.swift's canonical pose. Not a headset test.
import Foundation
import simd

@main enum HandProfileTests {
    static var checks = 0, failures = 0
    static func check(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok { failures += 1; print("FAIL: \(what)") }
    }
    typealias Profile = KleptonHandsProfile

    // MARK: Fixtures

    /// pew_pew.swift's canonical gun posture: thumb up, middle/ring/little curled, the index bent by `curl` (0..1).
    static func gun(_ curl: Float, hand: Int = 1, thumbOnMiddle: Bool = false) -> KleptonHandSample {
        let rotation = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3<Float>(1, 2, 3)))
        func p(_ v: SIMD3<Float>) -> SIMD3<Float> { rotation.act(SIMD3(v.x * (hand == 1 ? -1 : 1), v.y, v.z)) + SIMD3(1, 0.4, -1) }
        let k = [SIMD3<Float>(-0.025, 0.07, 0), SIMD3(0, 0.08, 0), SIMD3(0.02, 0.075, 0), SIMD3(0.045, 0.06, 0)]
        var fingers = k.map { v in KleptonFingerSample(base: p(v * 0.5), knuckle: p(v), tip: p(v * 0.75 + SIMD3(0, 0.025, 0))) }
        func segment(_ degrees: Float, _ length: Float) -> SIMD3<Float> {
            let a = degrees * .pi / 180
            return SIMD3(0, cos(a) * length, sin(a) * length)
        }
        let mcp = 80 * curl, pip = 100 * curl, dip = 65 * curl
        let middle = k[0] + segment(mcp, 0.038), distal = middle + segment(mcp + pip, 0.025)
        fingers[0].tip = p(distal + segment(mcp + pip + dip, 0.018))
        return .init(tracked: true, wrist: p(.zero), thumb: thumbOnMiddle ? fingers[1].tip : p(SIMD3(-0.10, 0.06, 0)),
                     thumbBase: p(SIMD3(-0.02, 0.01, 0)), thumbKnuckle: p(SIMD3(-0.05, 0.03, 0)),
                     indexMiddle: p(middle), indexDistal: p(distal), fingers: fingers)
    }
    /// hand_gestures.swift's open hand.
    static func openHand(hand: Int) -> KleptonHandSample {
        let knuckles: [SIMD3<Float>] = [SIMD3(-0.025, 0.07, 0), SIMD3(0, 0.08, 0), SIMD3(0.02, 0.075, 0), SIMD3(0.04, 0.06, 0)]
        var sample = KleptonHandSample(tracked: true, wrist: .zero, thumb: SIMD3(-0.06, 0.04, 0),
            indexMiddle: SIMD3(-0.025, 0.085, 0), indexDistal: SIMD3(-0.025, 0.105, 0),
            fingers: knuckles.map { .init(base: $0 * 0.5, knuckle: $0, tip: $0 + SIMD3(0, 0.08, 0)) })
        if hand == 0 {
            sample.thumb!.x *= -1; sample.indexMiddle!.x *= -1; sample.indexDistal!.x *= -1
            for i in 0..<4 { sample.fingers[i].base!.x *= -1; sample.fingers[i].knuckle!.x *= -1; sample.fingers[i].tip!.x *= -1 }
        }
        return sample
    }

    /// One weapon hand through the steps KleptonControllers.updateBareHands takes for gun curl: the mapper, Pew, the
    /// gun posture's priority over the stick, both delivery checks, the reset on a cancellation, then the published
    /// controls (KleptonGunCurlTrigger, through publishingGunCurl). `optical` is the alyx.opticalFire helper. Room,
    /// teleport and trace are left out.
    struct GunHand {
        var stream: KleptonHandGestureStream
        var pew = KleptonPewPew()
        var trigger = KleptonGunCurlTrigger()
        let optical: Bool
        var time = 1.0
        init(profile: Profile, optical: Bool) {
            stream = KleptonHandGestureStream(triggerMode: .pinch, profile: profile); self.optical = optical
        }
        mutating func step(_ sample: KleptonHandSample, competing: (inout KleptonGestureOutput) -> Void = { _ in })
            -> (published: KleptonGestureOutput, fire: KleptonPewPew.Output) {
            time += 1.0 / 90
            var input = stream.update(sample, hand: 1, observedAt: time, now: time, poseTracked: true)
            competing(&input)
            let fire = pew.update(sample, side: 1, scale: stream.handScale, observedAt: time, now: time, context: 1)
            if fire.posture {
                stream.disarmStick(); input.stick = .zero; input.stickTouched = false; input.stickClick = false
            }
            input.opticalFireMode = optical
            let early = KleptonFireDeliveryPolicy.evaluate(fire: fire, controls: input, enabled: true, poseReady: true,
                                                           blocked: false, reserved: false, interrupted: false)
            input.opticalFire = early.opticalFire
            if early.invalidateHistory && (fire.posture || fire.gate != .neutral) { pew.reset(at: time) }
            let final = KleptonFireDeliveryPolicy.evaluate(fire: fire, controls: input, enabled: true, poseReady: true,
                                                           blocked: false, reserved: false, interrupted: false)
            input.opticalFire = early.opticalFire && final.opticalFire
            return (trigger.publish(input, at: time, cancel: false), fire)
        }
        /// Neutral long enough to arm, then a pull: the published controls of every pull frame.
        mutating func pull(frames: Int = 6, competing: (inout KleptonGestureOutput) -> Void = { _ in }) -> [KleptonGestureOutput] {
            for _ in 0..<8 { _ = step(HandProfileTests.gun(0)) }
            return (0..<frames).map { _ in step(HandProfileTests.gun(0.7), competing: competing).published }
        }
    }

    static func loadPackages(_ folder: URL) throws -> [String: Profile] {
        let fm = FileManager.default
        var raw: [String: Data] = [:]
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            let file = folder.appendingPathComponent(name).appendingPathComponent("hands.json")
            if let data = try? Data(contentsOf: file) { raw[name] = data }
        }
        var done: [String: Profile] = [:]
        func build(_ id: String, _ chain: [String]) throws {
            guard done[id] == nil else { return }
            guard !chain.contains(id), let data = raw[id] else { throw Profile.LoadError.unknownBase(id) }
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let base = object?["base"] as? String { try build(base, chain + [id]) }
            done[id] = try Profile.decode(data, known: done)
        }
        for id in raw.keys.sorted() { try build(id, []) }
        return done
    }

    // MARK: Checks

    static func legacyConstants() {
        let a = Profile.alyx, t = a.thresholds.tuning
        // Build 98's literals in KleptonHandGestures.update, compared bit for bit.
        check(t.pinchClosed == 0.025 && t.pinchOpen == 0.05, "pinch 25/50 mm")
        check(t.curlClosed == 0.025 && t.curlOpen == 0.07, "finger curl 25/70 mm")
        check(t.dwell == 0.06, "60 ms pinch and grip dwell (GestureLatch's default delay)")
        check(t.gripGrace == 0.08, "80 ms hidden-finger grace on a held grip")
        check(t.stickArm == 0.10 && t.stickRange == 0.025, "stick: 100 ms arming, 25 mm full deflection")
        check(t.deadzone == 0.2 && t.stickSpan == 0.8, "stick: 20% deadzone over the remaining 0.8")
        check(t.inventoryGrace == 0.15 && t.inventoryGrace == KleptonHandGestures.inventoryMissingGrace,
              "selector grace 150 ms, the old inventoryMissingGrace")
        let old = KleptonThrowAssist.hand, new = a.throwAssist
        check(new != nil && new!.window == old.window && new!.hold == old.hold && new!.minPeak == old.minPeak
              && new!.minGain == old.minGain, "throw assist equals KleptonThrowAssist.hand")
        check(old.window == 0.20 && old.hold == 0.10 && old.minPeak == 1.2 && old.minGain == 1.25, "Build 93's throw numbers")
        check(KleptonThrowAssist(window: 0.15).hold == 0.10 && KleptonThrowAssist.controller.minGain == 1.25,
              "the controllers' assist keeps its defaults")
        check(a.assists.aimHold && a.assists.poseFilter, "aim hold and pose filter on")
        // Airlock (Build 100): rev 2 adds the catch assist and changes nothing else. Without it, at rev 1, the profile is
        // Build 99's (53060be) exactly, hash included.
        check(a.rev == 2 && a.assists.catch == Profile.build100Catch && a.assists.throw == Profile.build98Assists.throw,
              "rev 2: Build 98's assists plus the catch assist")
        var b99 = a; b99.rev = 1; b99.assists.catch = nil
        check(b99.sha == "7823a377ab5f", "alyx without the catch assist, at rev 1, is Build 99's profile (\(b99.sha))")
        let L = a.gestures.left, R = a.gestures.right
        check(L.indexPinch == .trigger && R.indexPinch == .trigger, "index pinch is the trigger")
        check(L.middlePinch == .secondary && R.middlePinch == .secondary, "middle pinch is B/Y")
        check(L.ringPinch == .primary && R.ringPinch == .primary, "ring pinch is A/X")
        check(L.littlePinch == .menu && R.littlePinch == .selector, "little pinch: Menu left, selector right")
        check(L.thumbToPalm == .stickClick && R.thumbToPalm == .stickClick, "thumb to palm clicks the stick")
        check(L.fingersCurl == .grip && R.fingersCurl == .grip && L.thumbOnIndex == .stick && R.thumbOnIndex == .stick,
              "curl is the grip, thumb on the index is the stick")
        check(a.triggers.weapon == [.pinch, .gunCurl] && a.triggers.offhand == [.pinch, .gunCurl],
              "Pew ran on both hands in Build 98")
        check(a.helpers == Profile.Helper.allCases.map(\.rawValue) && Profile.Helper.allCases.allSatisfy { a.has($0) },
              "all five Alyx helpers")
        check(a.weaponHand == .game && a.match.steamApp == [546560], "the game's weapon hand; Alyx's app id")
        check(a.doors.openvr.controllerType == nil && a.doors.openvr.bindingFile == nil && a.doors.openvr.reportGameHz == nil
              && a.doors.openxr.gripPitchDeg == nil && a.doors.openxr.aimPitchDeg == nil
              && a.pose.gripRotDeg == nil && a.pose.gripPosM == nil, "Alyx sets no env knob")
        // Every type's default initializer is `.alyx`, so the existing suites run Build 98's values.
        let defaults = KleptonHandGestures()
        check(defaults.tuning == t && defaults.gestures == a.gestures, "KleptonHandGestures() reads .alyx")
        check(KleptonHandGestures(triggerMode: .pinch).tuning == t, "init(triggerMode:) reads .alyx")
        check(Profile.current == .alyx, "the current profile defaults to .alyx (in the launcher build)")
        let g = Profile.generic
        check(g.gestures == a.gestures && g.thresholds == a.thresholds && g.assists == Profile.build98Assists
              && g.assists.catch == nil && g.weaponHand == a.weaponHand
              && !g.triggers.gunCurl && g.helpers.isEmpty,
              "without the launcher current is .generic: Build 98's hands, no gun curl and no helper, as that build ran")
        check(KleptonHandPoseFilter().smoothing, "the pose filter smooths by default")
        check(Profile.WeaponHand.game.index() == 1 && Profile.WeaponHand.game.index(game: 0) == 0
              && Profile.WeaponHand.left.index(game: 1) == 0 && Profile.WeaponHand.right.index() == 1,
              "weapon hand: the game's when known, else the right")
    }

    static func layering(_ packagesFolder: URL) {
        // Objects merge key by key; arrays and null replace.
        let base: [String: Any] = ["a": 1, "o": ["x": 1, "y": [1, 2]], "keep": "k", "n": 3]
        let top: [String: Any] = ["a": 2, "o": ["y": [9]], "n": NSNull()]
        let m = Profile.layered(top, over: base)
        let o = m["o"] as? [String: Any]
        check(m["a"] as? Int == 2 && m["keep"] as? String == "k" && m["n"] is NSNull, "top wins; untouched keys stay")
        check(o?["x"] as? Int == 1 && (o?["y"] as? [Int]) == [9], "objects merge, arrays replace")

        // Partial files: an override with only the keys it changes, on a fallback or on a named base.
        let known = ["alyx": Profile.alyx, "_default": Profile.generic]
        do {
            let p = try Profile.decode(Data(#"{"thresholds":{"dwellMs":80},"helpers":[]}"#.utf8), known: known,
                                       fallback: .alyx)
            check(p.thresholds.dwellMs == 80 && p.thresholds.pinchClosedMm == 25 && p.helpers.isEmpty && p.id == "alyx",
                  "an override keeps every key it does not set")
            let q = try Profile.decode(Data(#"{"base":"_default","id":"x","rev":3,"weaponHand":"left"}"#.utf8),
                                       known: known, fallback: .alyx)
            check(q.id == "x" && q.rev == 3 && q.base == "_default" && q.weaponHand == .left && q.helpers.isEmpty,
                  "a named base wins over the fallback")
            let r = try Profile.decode(Data(#"{"assists":{"throw":null},"doors":{"openvr":{"controllerType":"knuckles"}}}"#.utf8),
                                       known: known, fallback: .alyx)
            check(r.assists.throw == nil && r.throwAssist == nil && r.assists.aimHold, "null turns the throw assist off")
            check(r.doors.openvr.controllerType == "knuckles" && r.doors.openvr.skeleton == "full", "a door knob is set")
        } catch { check(false, "partial overrides decode: \(error)") }
        func refuses(_ json: String, _ what: String) {
            do { _ = try Profile.decode(Data(json.utf8), known: known, fallback: .alyx); check(false, what) } catch { check(true, what) }
        }
        refuses(#"{"base":"nope"}"#, "an unknown base is refused")
        refuses(#"{"schema":2}"#, "another schema is refused")
        refuses(#"[1,2]"#, "a file that is not an object is refused")
        refuses(#"{"weaponHand":"both"}"#, "an unknown weapon hand is refused")
        refuses(#"{"gestures":{"left":{"indexPinch":"fire"}}}"#, "an unknown Touch control is refused")
        // The generator's checks, for overrides (which it never sees): each refusal leaves the chosen profile in play.
        refuses(#"{"thresholds":{"pinchCloseMm":20}}"#, "a misspelled key is refused, not skipped")
        refuses(#"{"thresholdz":{"pinchClosedMm":20}}"#, "a misspelled object is refused")
        refuses(#"{"assists":{"throw":{"windowS":0.2,"holdS":0.1,"minPeak":1.2,"minGain":1.25,"extra":1}}}"#,
                "an unknown key inside an optional object is refused")
        refuses(#"{"pose":{"gripRotDeg":{"left":[1,2,3],"lefty":[1,2,3]}}}"#, "an unknown hand is refused")
        refuses(#"{"assists":{"evidence":"why"}}"#, "evidence is free text at the top only")
        refuses(#"{"thresholds":{"pinchClosedMm":50,"pinchOpenMm":25}}"#, "swapped pinch distances are refused")
        refuses(#"{"thresholds":{"curlClosedMm":0}}"#, "a zero curl distance is refused")
        refuses(#"{"thresholds":{"stickRangeMm":0}}"#, "a zero stick range is refused")
        refuses(#"{"thresholds":{"deadzone":1.5}}"#, "a deadzone of 1 or more is refused")
        refuses(#"{"thresholds":{"deadzone":-0.1}}"#, "a negative deadzone is refused")
        refuses(#"{"thresholds":{"dwellMs":-1}}"#, "a negative dwell is refused")
        refuses(#"{"pose":{"gripRotDeg":{"left":[1,2]}}}"#, "a grip rotation that is not x,y,z is refused")
        refuses(#"{"pose":{"gripPosM":{"right":[0,0,0,1]}}}"#, "a grip offset that is not x,y,z is refused")
        refuses(#"{"helpers":["alyx.opticalFir"]}"#, "an unknown helper is refused")
        refuses(#"{"helpers":["alyx.observers","alyx.observers"]}"#, "a helper named twice is refused")
        refuses(#"{"triggers":{"weapon":["pinch","pinch"]}}"#, "a trigger source named twice is refused")
        refuses(#"{"gestures":{"right":{"indexPinch":"grip"}}}"#, "a pinch cannot be the grip")
        refuses(#"{"gestures":{"left":{"middlePinch":"stick"}}}"#, "a pinch cannot be the stick")
        refuses(#"{"gestures":{"left":{"thumbToPalm":"selector"}}}"#, "thumb to palm cannot be the selector")
        refuses(#"{"gestures":{"left":{"fingersCurl":"trigger"}}}"#, "the finger curl is the grip or nothing")
        refuses(#"{"gestures":{"left":{"thumbOnIndex":"primary"}}}"#, "the thumb on the index is the stick or nothing")
        refuses(#"{"doors":{"openxr":{"hands":"all"}}}"#, "an unknown OpenXR hands mode is refused")
        // Airlock (Build 100): the catch assist's limits (the generator's validate() has the same).
        refuses(#"{"assists":{"catch":{"closeCurl":0.35}}}"#, "a catch press at the grip's release threshold is refused")
        refuses(#"{"assists":{"catch":{"twoFingerCurl":1.2}}}"#, "a two-finger catch curl over 1 is refused")
        refuses(#"{"assists":{"catch":{"windowS":0}}}"#, "a zero catch window is refused")
        refuses(#"{"assists":{"catch":{"windowS":3}}}"#, "a catch window over 2 s is refused")
        refuses(#"{"assists":{"catch":{"dwellMs":-1}}}"#, "a negative catch dwell is refused")
        refuses(#"{"assists":{"catch":{"maxFistS":0}}}"#, "a zero longest fist is refused")
        refuses(#"{"assists":{"catch":{"maxPinchS":0}}}"#, "a zero longest pinch is refused")
        refuses(#"{"assists":{"catch":{"minPeak":-1}}}"#, "a negative catch speed is refused")
        refuses(#"{"assists":{"catch":{"hands":"weapon"}}}"#, "an unknown catch hands value is refused")
        refuses(#"{"assists":{"catch":{"windowS":0.8,"windowMs":800}}}"#, "an unknown key in the catch assist is refused")
        refuses(#"{"base":"_default","assists":{"catch":{"windowS":0.8}}}"#,
                "a partial catch assist on a base without one is refused (its other numbers are missing)")
        do {
            let e = try Profile.decode(Data(#"{"evidence":"why","thresholds":{"pinchClosedMm":20}}"#.utf8), known: known,
                                       fallback: .alyx)
            check(e.thresholds.pinchClosedMm == 20, "evidence at the top is allowed, as in the packages")
            let open = try Profile.decode(Data(#"{"pose":{"gripRotDeg":{"left":[1,2,3],"right":null}},"assists":{"throw":null}}"#.utf8),
                                          known: known, fallback: .alyx)
            check(open.pose.gripRotDeg?.left == [1, 2, 3] && open.assists.throw == nil, "valid optional values decode")
        } catch { check(false, "valid overrides decode: \(error)") }
        do {
            _ = try Profile.decode(Data(#"{"thresholds":{"pinchCloseMm":20}}"#.utf8), known: known, fallback: .alyx)
        } catch {
            check("\(error)" == "unknown key thresholds.pinchCloseMm (schema 1)", "the refusal names the key (\(error))")
        }
        for (id, p) in Profile.packaged.sorted(by: { $0.key < $1.key }) {
            do { try p.validate(); check(true, "\(id) validates") } catch { check(false, "\(id) validates: \(error)") }
        }
        do {
            // A compiled profile names its base; layering a complete file on it changes nothing.
            let round = try Profile.decode(JSONSerialization.data(withJSONObject: Profile.alyx.jsonObject()),
                                           known: ["_default-shooter": .genericShooter])
            check(round == .alyx, "a profile survives its own JSON")
        } catch { check(false, "JSON round trip: \(error)") }

        // The packages, layered here from their JSON, against what tools/gen_hands_profiles.py compiled.
        do {
            let json = try loadPackages(packagesFolder)
            check(Set(json.keys) == Set(Profile.packaged.keys), "the generated file has every package (\(json.keys.sorted()))")
            for (id, p) in json.sorted(by: { $0.key < $1.key }) {
                check(Profile.packaged[id] == p, "the generated Swift for \(id) matches its JSON")
            }
            check(json["alyx"] == .alyx, "packages/alyx/hands.json is exactly .alyx (Build 98 plus the catch assist)")
            check(json["_default"]?.assists.catch == nil && json["_default-shooter"]?.assists.catch == nil,
                  "the defaults have no catch assist")
            check(json["_default"] == .generic, "packages/_default is .generic")
            check(json["_default-shooter"] == .genericShooter, "packages/_default-shooter is .genericShooter")
            check(json["_default-shooter"]?.base == "_default" && json["alyx"]?.base == "_default-shooter", "bases chain")
            check(json["_default-shooter"]?.triggers.weapon == [.pinch, .gunCurl]
                  && json["_default-shooter"]?.triggers.offhand == [.pinch], "gun curl on the weapon hand only")
        } catch { check(false, "packages load: \(error)") }

        let sha = Profile.alyx.sha
        check(sha.count == 12 && sha.allSatisfy(\.isHexDigit), "a 12-digit hash")
        check(sha == Profile.packaged["alyx"]?.sha && sha != Profile.genericShooter.sha && sha != Profile.generic.sha,
              "the hash follows the content")
        var renamed = Profile.alyx; renamed.thresholds.dwellMs = 61
        check(renamed.sha != sha, "any value changes the hash")
        let line = Profile.alyx.logLine(source: "packaged", built: Set(Profile.Helper.allCases))
        check(line.hasPrefix("profile id=alyx rev=2 sha=\(sha) helpers=alyx.opticalFire,alyx.pointTeleport,"
                             + "alyx.slidePriority,alyx.pistolSupport,alyx.observers weapon=game"), "the profile line")
        check(line.contains("triggers=weapon:pinch+gunCurl,offhand:pinch+gunCurl source=packaged") && !line.contains("unavailable"),
              "the profile line's triggers and source")
        let bare = Profile.alyx.logLine(source: "default", built: [])
        check(bare.contains("helpers=none") && bare.contains("unavailable=alyx.opticalFire,"), "a build without the helpers says so")
        check(!line.contains("gunCurl=") && !line.contains("teleport=") && !line.contains("catch="),
              "no switches unless the caller gives them")
        let switches = Profile.alyx.logLine(source: "packaged", built: [], gunCurl: true, teleport: false)
        check(switches.hasSuffix(" gunCurl=on teleport=off"), "the session's switches end the line")
    }

    /// packages/fallout4vr: the supported part of docs/FALLOUT4VR.md section 6.5's draft (the rest is in its
    /// PROPOSALS.md), chosen for Steam app 611660 by the launcher's own selection, and Alyx's profile unchanged.
    static func fallout4vr(_ packagesFolder: URL) {
        let packaged = Profile.packaged
        guard let fo = packaged["fallout4vr"] else { check(false, "packages/fallout4vr is compiled in"); return }
        // Selection, as AirlockInput.applyHandsProfile makes it (before its developer toggle and override file).
        check(Profile.forSteamApp(611660, in: packaged) == fo, "Steam app 611660 resolves to fallout4vr")
        check(Profile.forSteamApp(546560, in: packaged) == .alyx, "Steam app 546560 still resolves to alyx, exactly")
        check(Profile.forSteamApp(450390, in: packaged).id == "_default-shooter", "an unclaimed app plays _default-shooter")
        check(Profile.forSteamApp(611660, in: [:]) == .genericShooter, "with no packages at all, .genericShooter")
        check(Profile.forSteamApp(611660, in: packaged.filter { $0.key != "fallout4vr" }).id == "_default-shooter",
              "without its package, 611660 falls back to _default-shooter")
        check(fo.match.steamApp == [611660] && !fo.match.steamApp.contains(546560), "fallout4vr claims 611660 and not 546560")
        check(packaged.values.filter { $0.match.steamApp.contains(611660) }.map(\.id) == ["fallout4vr"]
              && packaged.values.filter { $0.match.steamApp.contains(546560) }.map(\.id) == ["alyx"],
              "one profile per game")
        // Alyx: the compiled package is the in-code constant, rev 2 (Build 100, the catch assist) has its own hash, and
        // without the catch assist at rev 1 it is the hash Build 99 (53060be) computes for .alyx.
        check(packaged["alyx"] == .alyx, "the packaged alyx profile is still .alyx")
        check(Profile.alyx.sha == "661fae8957a7" && packaged["alyx"]?.sha == "661fae8957a7",
              "alyx rev 2's hash (\(Profile.alyx.sha))")
        var b99 = Profile.alyx; b99.rev = 1; b99.assists.catch = nil
        check(b99.sha == "7823a377ab5f", "and Build 99's without the catch assist")
        check(Profile.genericShooter.sha == "52532d8e9c86" && packaged["_default-shooter"] == .genericShooter,
              "_default-shooter (fallout4vr's base) is unchanged")
        check(fo.sha != Profile.alyx.sha && fo.sha != Profile.genericShooter.sha, "fallout4vr has its own hash")
        // What the file says: _default-shooter's hands, the right hand as the weapon hand, the draft's door knobs.
        do { try fo.validate(); check(true, "fallout4vr validates") } catch { check(false, "fallout4vr validates: \(error)") }
        check(fo.schema == 1 && fo.rev == 1 && fo.base == "_default-shooter", "schema 1, rev 1, on _default-shooter")
        check(fo.weaponHand == .right && fo.weaponHand.index() == 1 && fo.weaponHand.index(game: 0) == 1,
              "the weapon hand is the right, whatever SetDominantHand would say (the game never calls it)")
        check(fo.gestures == Profile.build98Gestures && fo.thresholds == Profile.build98Thresholds,
              "the shooter's gesture table and the draft's thresholds (Build 98's values)")
        check(fo.triggers.weapon == [.pinch, .gunCurl] && fo.triggers.offhand == [.pinch], "gun curl on the weapon hand only")
        // Roles to sides, as KleptonControllers resolves them: the weapon hand is weaponHand.index() (`.right` never
        // asks the shim's klvr_input_weapon_hand), and gunCurl(hand:weaponHand:) reads triggers.sources(weapon:) for
        // that hand's role.
        for hand in 0...1 {
            let sources = fo.triggers.sources(weapon: hand == fo.weaponHand.index())
            check(sources.contains(.gunCurl) == (hand == 1) && sources.contains(.pinch),
                  "hand \(hand): gun curl \(hand == 1 ? "on" : "off"), the trigger pinch on")
        }
        check(fo.assists == Profile.build98Assists && fo.throwAssist != nil && fo.assists.aimHold,
              "throw assist 0.2 s / 0.1 s / 1.2 and the aim hold")
        check(fo.helpers.isEmpty && !Profile.Helper.allCases.contains { fo.has($0) }, "no Alyx helper")
        check(fo.doors.openvr.controllerType == "oculus_touch" && fo.doors.openvr.bindingFile == nil
              && fo.doors.openvr.skeleton == "off" && fo.doors.openvr.reportGameHz == nil && fo.doors.openxr.hands == "off",
              "Touch, no binding file, skeleton off, game-rate report left to the runtime, no OpenXR hands")
        check(fo.pose.gripRotDeg == nil && fo.pose.gripPosM == nil && fo.doors.openxr.gripPitchDeg == nil
              && fo.doors.openxr.aimPitchDeg == nil, "no pose offsets until step 11 measures them")
        do {
            let json = try loadPackages(packagesFolder)
            check(json["fallout4vr"] == fo, "packages/fallout4vr/hands.json matches the generated Swift")
        } catch { check(false, "packages load: \(error)") }
        let line = fo.logLine(source: "packaged", built: Set(Profile.Helper.allCases))
        check(line.hasPrefix("profile id=fallout4vr rev=1 sha=\(fo.sha) helpers=none weapon=right"), "its profile line (\(line))")
        // GunHand runs hand 1 in pinch mode and reads only the optical helper from the profile, so this proves only
        // that: fallout4vr has no optical helper, so a pull is the plain trigger, never the optical-fire bits Alyx's
        // route reads. Which hand curls is the roles-to-sides check above.
        var hand = GunHand(profile: fo, optical: fo.has(.opticalFire))
        let pulled = hand.pull()
        check(pulled.contains { $0.trigger == 1 } && pulled.allSatisfy { $0.rawButtons(hand: 1) & 0x00C0_0000 == 0 },
              "without the optical helper, a pull publishes the plain trigger")
        // The table's pinches as the raw bits each hand publishes (kl_ovrp.h's KL_OVRP_RAW_*), with the selector on
        // the weapon hand only, as KleptonControllers sets it. The pinned platform layer turns them into KLVR_BTN_*
        // (klvr_platform_klepton.c:718-736), and runtime/openvr/tests/test_shim.cpp checks what legacy
        // GetControllerState then reports for each (B/Y ApplicationMenu, stick click Axis0, trigger Axis1).
        let expected: [[(finger: Int, raw: UInt32, what: String)]] = [
            [(0, 0x1000_0000, "LT (Pip-Boy)"), (1, 0x200, "Y"), (2, 0x100, "X"), (3, 0x10_0000, "Menu")],
            [(0, 0x0400_0000, "RT (fire)"), (1, 0x2, "B (VATS, interim)"), (2, 0x1, "A"),
             (3, 0x4, "R stick click (favourites)")],
        ]
        for side in 0...1 {
            for row in expected[side] {
                var m = KleptonHandGestures(triggerMode: .pinch, profile: fo)
                m.inventoryPinch = side == fo.weaponHand.index()
                var time = 1.0, out = KleptonGestureOutput()
                let open = openHand(hand: side)
                var pinch = open; pinch.thumb = pinch.fingers[row.finger].tip
                for _ in 0..<10 { time += 0.02; _ = m.update(open, hand: side, at: time) }
                for _ in 0..<10 { time += 0.02; out = m.update(pinch, hand: side, at: time) }
                let raw = out.rawButtons(hand: side)
                let name = "\(side == 0 ? "left" : "right") pinch \(row.finger)"
                check(raw == row.raw && (row.finger != 0 || out.trigger == 1),
                      "\(name) publishes \(row.what) (raw \(String(raw, radix: 16)))")
            }
        }
    }

    static func gestureTable() {
        // The table is live, not documentation: remapping it changes what the same pinch presses.
        var swapped = Profile.alyx
        swapped.gestures.right.middlePinch = .primary; swapped.gestures.right.ringPinch = .secondary
        var m = KleptonHandGestures(triggerMode: .pinch, profile: swapped), time = 1.0
        func drive(_ s: KleptonHandSample, _ hand: Int = 1, frames: Int = 10) -> KleptonGestureOutput {
            var out = KleptonGestureOutput()
            for _ in 0..<frames { time += 0.02; out = m.update(s, hand: hand, at: time) }
            return out
        }
        let open = openHand(hand: 1)
        _ = drive(open)
        var middle = open; middle.thumb = middle.fingers[1].tip
        let o = drive(middle)
        check(o.primary && !o.secondary && o.rawButtons(hand: 1) & 0x1 != 0, "a remapped middle pinch presses A")
        _ = drive(open)
        // hand_gestures.swift's virtual-stick fist (right hand), thumb resting on the curled index.
        var stick = open
        for i in 0...3 { stick.fingers[i].tip = (stick.fingers[i].base! + stick.fingers[i].knuckle!) * 0.5 }
        stick.indexMiddle = SIMD3(-0.025, 0.065, 0.03); stick.indexDistal = SIMD3(-0.025, 0.055, 0.025)
        stick.thumb = (stick.indexMiddle! + stick.indexDistal!) * 0.5 + SIMD3(0, 0, 0.01)
        m = KleptonHandGestures(triggerMode: .pinch, profile: .alyx)
        _ = drive(open)
        let fist = drive(stick)
        check(fist.stickTouched && fist.grip == 1, "under .alyx the fist is the stick and the grip")
        var noStick = Profile.alyx; noStick.gestures.right.thumbOnIndex = .none; noStick.gestures.right.fingersCurl = .none
        m = KleptonHandGestures(triggerMode: .pinch, profile: noStick)
        _ = drive(open)
        let s = drive(stick)
        check(!s.stickTouched && s.stick == .zero && s.grip == 0, "a profile without the stick and the grip has neither")
        var noTrigger = Profile.alyx; noTrigger.gestures.right.indexPinch = .none
        m = KleptonHandGestures(triggerMode: .pinch, profile: noTrigger)
        _ = drive(open)
        var index = open; index.thumb = index.fingers[0].tip
        let n = drive(index)
        check(n.trigger == 0 && n.rawButtons(hand: 1) == 0 && n.triggerDiagnostic == .otherGesture, "no trigger pinch, no trigger")
        var selector = KleptonHandGestures(triggerMode: .pinch, profile: .alyx)
        time = 1.0
        var little = open; little.thumb = little.fingers[3].tip
        for _ in 0..<10 { time += 0.02; _ = selector.update(open, hand: 1, at: time) }
        var out = KleptonGestureOutput()
        for _ in 0..<10 { time += 0.02; out = selector.update(little, hand: 1, at: time) }
        check(out.stickClick, "the selector clicks on the weapon hand")
        selector.inventoryPinch = false
        for _ in 0..<10 { time += 0.02; _ = selector.update(open, hand: 1, at: time) }
        for _ in 0..<10 { time += 0.02; out = selector.update(little, hand: 1, at: time) }
        check(!out.stickClick && !out.menu, "and nowhere else")
    }

    static func gunCurl() {
        // Generic: no optical-fire helper, so an admitted pull is the trigger itself.
        var generic = GunHand(profile: .genericShooter, optical: false)
        let pulled = generic.pull()
        check(pulled.contains { $0.trigger == 1 }, "a gun curl reaches the trigger")
        for o in pulled where o.trigger == 1 {
            let b = o.rawButtons(hand: 1)
            check(b & 0x0400_0000 != 0, "with the right trigger's raw bit")
            check(b & 0x00C0_0000 == 0, "and no optical-fire bits")
            check(o.opticalFire && !o.opticalFireMode, "the press is the Pew output's own")
        }
        let released = (0..<6).map { _ in generic.step(gun(0)).published }
        check(released.last?.trigger == 0, "opening the finger releases the trigger")
        // Alyx: the helper's optical bits carry the press and the trigger stays the pinch's.
        var alyx = GunHand(profile: .alyx, optical: true)
        let shot = alyx.pull()
        check(shot.contains { $0.rawButtons(hand: 1) & 0x00C0_0000 == 0x00C0_0000 }, "Alyx fires through the optical bits")
        check(shot.allSatisfy { $0.trigger == 0 && $0.rawButtons(hand: 1) & 0x0400_0000 == 0 && $0.opticalFireMode },
              "and its trigger stays the pinch's")
        // A competing pinch cancels the fire, and the same held pull cannot fire again until the finger rearms.
        var contested = GunHand(profile: .genericShooter, optical: false)
        let blocked = contested.pull(competing: { $0.secondary = true })
        check(blocked.allSatisfy { $0.trigger == 0 && $0.rawButtons(hand: 1) & 0x0400_0000 == 0 },
              "a pull under a middle pinch never fires")
        check(blocked.allSatisfy { $0.rawButtons(hand: 1) & 0x2 != 0 }, "the pinch itself still presses B")
        var held = GunHand(profile: .genericShooter, optical: false)
        check(held.pull().contains { $0.trigger == 1 }, "the pull fires")
        let cancelled = held.step(gun(0.7), competing: { $0.primary = true })
        check(cancelled.published.trigger == 0 && !cancelled.published.opticalFire, "a ring pinch cancels it at once")
        let after = (0..<6).map { _ in held.step(gun(0.7)).published }
        check(after.allSatisfy { $0.trigger == 0 }, "the held pull does not fire again")
        check(held.pull().contains { $0.trigger == 1 }, "a fresh pull from neutral fires again")
        // A real thumb-middle contact is the mapper's pinch and Pew's thumb rejection at once: still no fire.
        var touching = GunHand(profile: .genericShooter, optical: false)
        for _ in 0..<8 { _ = touching.step(gun(0)) }
        let touch = (0..<8).map { _ in touching.step(gun(0.7, thumbOnMiddle: true)) }
        check(touch.allSatisfy { $0.published.trigger == 0 }, "a thumb on the middle fingertip never fires")
        // The roles: gun curl on the weapon hand in the shooter profile, on both in Alyx's, nowhere in _default.
        let shooter = Profile.genericShooter.triggers
        check(shooter.sources(weapon: true).contains(.gunCurl) && !shooter.sources(weapon: false).contains(.gunCurl)
              && shooter.gunCurl && !Profile.generic.triggers.gunCurl && Profile.alyx.triggers.sources(weapon: false).contains(.gunCurl),
              "gun curl per role")
        // Untouched controls pass through unchanged.
        var idle = KleptonGestureOutput(); idle.trigger = 0.4; idle.opticalFire = false
        check(idle.publishingGunCurl().trigger == 0.4, "no press, no change")
        var modeOnly = KleptonGestureOutput(); modeOnly.opticalFireMode = true; modeOnly.opticalFire = true
        check(modeOnly.publishingGunCurl().trigger == 0, "the optical helper's press never becomes the trigger")
    }

    static func gunCurlHold() {
        // KleptonGunCurlTrigger: the trigger path's stand-in for the native optical latch.
        var h = KleptonGunCurlTrigger()
        var admitted = KleptonGestureOutput(); admitted.opticalFire = true
        let dropped = KleptonGestureOutput()
        check(h.publish(admitted, at: 1.0, cancel: false).trigger == 1, "an admitted pull is the trigger")
        let kept = h.publish(dropped, at: 1.011, cancel: false)
        check(kept.trigger == 1 && kept.rawButtons(hand: 1) & 0x0400_0000 != 0 && kept.rawButtons(hand: 1) & 0x00C0_0000 == 0,
              "dropped a frame later, it stays up, with its raw bit and no optical bits")
        check(h.publish(dropped, at: 1.022, cancel: false).trigger == 1, "for two or three game polls")
        check(h.publish(dropped, at: 1.031, cancel: false).trigger == 0, "then lets go, 30 ms after it rose")
        check(h.publish(dropped, at: 1.042, cancel: false).trigger == 0, "and stays down")
        _ = h.publish(admitted, at: 2.0, cancel: false); _ = h.publish(admitted, at: 2.1, cancel: false)
        check(h.publish(dropped, at: 2.111, cancel: false).trigger == 0, "a press longer than that releases with the policy")
        _ = h.publish(admitted, at: 3.0, cancel: false)
        check(h.publish(dropped, at: 3.011, cancel: true).trigger == 0, "a hard cancellation drops it at once")
        check(h.publish(dropped, at: 3.02, cancel: false).trigger == 0, "and does not bring it back")
        _ = h.publish(admitted, at: 3.5, cancel: false)
        check(h.publish(dropped, at: .nan, cancel: false).trigger == 0, "a bad clock drops it")
        var optical = admitted; optical.opticalFireMode = true
        var opticalDropped = dropped; opticalDropped.opticalFireMode = true
        check(h.publish(optical, at: 4.0, cancel: false).trigger == 0, "the optical helper's press never becomes the trigger")
        check(h.publish(opticalDropped, at: 4.011, cancel: false).trigger == 0, "nor is it held here (the native latch holds it)")
        var pinch = dropped; pinch.trigger = 0.4
        check(h.publish(pinch, at: 5.0, cancel: false).trigger == 0.4, "the pinch's own level passes through")
        // A real pull through Pew and both delivery checks, cancelled by a ring pinch one frame after it was admitted.
        var quick = GunHand(profile: .genericShooter, optical: false)
        for _ in 0..<8 { _ = quick.step(gun(0)) }
        var first: KleptonGestureOutput?
        for _ in 0..<12 where first == nil {
            let o = quick.step(gun(0.7)).published
            if o.trigger == 1 { first = o }
        }
        check(first?.opticalFire == true, "the pull is admitted")
        let next = quick.step(gun(0.7), competing: { $0.primary = true }).published
        check(next.trigger == 1 && !next.opticalFire && next.primary,
              "cancelled a frame after it was admitted, the trigger stays up for the game's poll")
        let later = (0..<3).map { _ in quick.step(gun(0.7), competing: { $0.primary = true }).published }
        check(later.last?.trigger == 0, "then lets go")
        // Alyx (optical helper): the same cancellation drops the published level at once; the native latch has the press.
        var alyx = GunHand(profile: .alyx, optical: true)
        for _ in 0..<8 { _ = alyx.step(gun(0)) }
        var fired = false
        for _ in 0..<12 where !fired { fired = alyx.step(gun(0.7)).published.opticalFire }
        let alyxNext = alyx.step(gun(0.7), competing: { $0.primary = true }).published
        check(fired && !alyxNext.opticalFire && alyxNext.trigger == 0, "Alyx's optical path is unchanged")
    }

    /// The gun-curl row each packaged profile publishes on its weapon hand, in hand_gestures' row format, for
    /// test_hand_bindings' per-profile run: an empty file when the profile has no gun curl there.
    static func gunCurlRows(_ folder: URL) throws {
        for (id, p) in Profile.packaged.sorted(by: { $0.key < $1.key }) {
            var text = ""
            if p.triggers.sources(weapon: true).contains(.gunCurl) {
                // GunHand drives the right hand: the weapon hand of `game` (and `right`) without the game's answer.
                check(p.weaponHand != .left, "\(id): its weapon hand is the right one, as the row says")
                var hand = GunHand(profile: p, optical: p.has(.opticalFire))
                for _ in 0..<8 { _ = hand.step(gun(0)) }
                let pulled = (0..<12).map { _ in hand.step(gun(0.7)).published }
                if let o = pulled.first(where: { $0.opticalFire }) {
                    text = "guncurl\t1\t\(o.rawButtons(hand: 1))\t\(o.rawTouches(hand: 1))\t\(o.trigger)\t\(o.grip)"
                        + "\t\(o.stick.x)\t\(o.stick.y)\n"
                } else { check(false, "\(id): a gun curl is admitted") }
            }
            try text.write(to: folder.appendingPathComponent("guncurl-\(id).tsv"), atomically: true, encoding: .utf8)
        }
    }

    static func poseFilter() {
        var raw = KleptonHandPoseFilter(); raw.smoothing = false
        var smooth = KleptonHandPoseFilter()
        var same = true, smoothed = false
        let q = simd_quatf(angle: 0.3, axis: SIMD3(0, 1, 0))
        for i in 0..<40 {
            let t = 1.0 + Double(i) / 90
            let p = SIMD3<Float>(0.1, 1.2, -0.3) + SIMD3(Float(i % 2) * 0.004, 0, 0)
            let r = raw.update(position: p, orientation: q, pinchClosing: false, gripping: false, at: t)
            let s = smooth.update(position: p, orientation: q, pinchClosing: false, gripping: false, at: t)
            if r?.position != p { same = false }
            if let s, s.position != p { smoothed = true }
        }
        check(same && smoothed, "poseFilter false publishes the tracked pose; true smooths it")
        raw.reset()
        check(!raw.smoothing, "a reset keeps the profile's choice")
        check(raw.update(position: SIMD3(.nan, 0, 0), orientation: q, pinchClosing: false, gripping: false, at: 3) == nil,
              "an unsmoothed pose is still validated")
    }

    static func summary() -> [String] {
        typealias S = KleptonHandsSummary
        check(S.pressed(buttons: 0x0400_0000, touches: 0, hand: 1, curl: false) == 1, "right trigger bit")
        check(S.pressed(buttons: 0x1000_0000 | 0x2000_0000, touches: 0, hand: 0, curl: false) == 0b11, "left trigger and grip")
        check(S.pressed(buttons: 0x1, touches: 0, hand: 1, curl: false) == 1 << 2 && S.pressed(buttons: 0x100, touches: 0, hand: 0, curl: false) == 1 << 2,
              "A / X")
        check(S.pressed(buttons: 0x200, touches: 0, hand: 0, curl: false) == 1 << 3 && S.pressed(buttons: 0x10_0000, touches: 0, hand: 0, curl: false) == 1 << 4,
              "Y and Menu")
        check(S.pressed(buttons: 0x4, touches: 0x4, hand: 1, curl: false) == (1 << 5) | (1 << 6)
              && S.pressed(buttons: 0, touches: 0x4, hand: 1, curl: true) == (1 << 6) | (1 << 7),
              "stick click (on a touching thumb), stick touch, curl")
        check(S.pressed(buttons: 0x400, touches: 0, hand: 0, curl: false) == 1 << 5,
              "a hands click without the thumb on the index is not a touch (the hands pass touches that are not presses)")
        // A controller thumb resting on the stick clicks twice and lifts 50 ms after the second release: one touch.
        var pad = S(input: "controllers"), pt = 10.0
        func thumb(_ buttons: UInt32, _ touches: UInt32, _ frames: Int) {
            for _ in 0..<frames {
                pad.observe(hand: 1, pressed: S.pressed(buttons: buttons, touches: touches, hand: 1, curl: false),
                            tracked: true, at: pt)
                pt += 0.01
            }
        }
        thumb(0, 0x4, 20); thumb(0x4, 0x4, 10); thumb(0, 0x4, 20); thumb(0x4, 0x4, 10); thumb(0, 0x4, 5); thumb(0, 0, 2)
        let padLine = pad.lines(at: pt, force: true)?.first ?? ""
        check(padLine.contains("stick=1,0.650,0,0") && padLine.contains("stickclick=2,0.200,0,0"),
              "a resting thumb that clicks twice is one stick touch and two clicks (\(padLine))")
        var s = S(input: "hands")
        var t = 100.0
        func frame(_ mask: UInt8, tracked: Bool = true, hand: Int = 1) { s.observe(hand: hand, pressed: mask, tracked: tracked, at: t); t += 0.01 }
        frame(0)
        for _ in 0..<20 { frame(1) }                 // a 200 ms trigger press
        frame(0)
        for _ in 0..<3 { frame(1) }                  // a 30 ms one: short
        frame(0)
        for _ in 0..<5 { frame(0, tracked: false) }  // tracking lost
        frame(0)
        for _ in 0..<10 { frame(1 << 2) }            // A, 10 ms after the hand came back: near a loss
        frame(0)
        for _ in 0..<10 { frame(1 << 1) }            // a grip still held at the window's end
        check(s.lines(at: t) == nil, "nothing before 30 s")
        t = 131
        let lines = s.lines(at: t) ?? []
        check(lines.count == 1 && lines[0].hasPrefix("hand=R input=hands span_s=31.0 frames="), "one line, the right hand's")
        let line = lines.first ?? ""
        check(line.contains("lost_frames=5"), "lost frames counted")
        check(line.contains("trigger=2,0.230,1,0"), "two trigger presses, 230 ms held, one short (\(line))")
        check(line.contains("a=1,0.100,0,1"), "the A press counts as near a tracking loss")
        check(line.contains("grip=1,") && !line.contains("grip=1,0.000"), "a held grip counts its time so far")
        check(line.contains("curl=0,0.000,0,0") && line.contains("b=0,0.000,0,0"), "untouched components read zero")
        t = 132
        frame(0)                                     // the grip opens a second into the next window
        check(s.lines(at: t + 31)?.first?.contains("grip=0,1.000,0,0") == true, "the rest of the hold lands in the next window")
        check(s.lines(at: t + 70) == nil, "an idle window logs nothing")
        var flush = S(input: "controllers")
        flush.observe(hand: 0, pressed: 1, tracked: true, at: 5)
        flush.observe(hand: 0, pressed: 0, tracked: true, at: 5.5)
        let forced = flush.lines(at: 6, force: true) ?? []
        check(forced.count == 1 && forced[0].hasPrefix("hand=L input=controllers span_s=1.0"), "forced at the session's end")
        return lines + forced
    }

    /// Airlock (Build 100): `[catch]` lines as KleptonControllers logs them (KleptonCatchWindow.logLine and
    /// KleptonCatchAssist.Miss.logLine, on a clock that is the seconds since 12:00:00 on the boot log's), and the game's
    /// KLPLAY lines for the same pulls, each twice as the observer writes them. The game clock starts 0.37 s after
    /// 12:00:00 and stops for 0.4 s at game time 25 (a hitch), so no event falls on a whole second and the offset drifts;
    /// unrelated events every 0.38 s before the hitch and every 0.56 s after it stand in for a session's others (fitting
    /// one minute's offset across the hitch, as the max over a minute did, places the pulls before it 0.4 s late; a
    /// lone line can only be placed within half a second, whatever the fit). Five pulls (the last
    /// two 0.5 s apart, one catch after both), a window after three of them (an assisted grip held 0.4 s with a catch on
    /// it, a stock grip and a catch, an expired window), a window with no pull near it (an assisted grip dropped after
    /// 0.03 s, 0.3 s ahead of the stock press), three catches, and a near miss. `truth` is each pull's and catch's real
    /// moment, seconds after 12:00:00 (run_hand_tests.sh checks the scorecard places them within 0.06 s).
    static func catchFixture() -> (boot: [String], console: [String], truth: [String]) {
        func at(_ s: Double) -> String { String(format: "2026-10-21 12:00:%06.3f KleptonAlyx[1:2]", s) }
        func wall(_ g: Double) -> Double { g + (g < 25 ? 0.37 : 0.77) }
        var a = KleptonCatchWindow(source: .fist, lockHeld: 0.22, peak: 3.41, towardHead: 0.62, up: 0.41,
                                   opened: wall(10.10), until: wall(10.90))
        a.assistedAt = wall(10.57); a.assistedCurl = 0.68; a.assistedHeld = 0.4; a.stockSettled = true; a.end = .assisted
        var b = KleptonCatchWindow(source: .pinch, lockHeld: 0.41, peak: 1.52, towardHead: 0.3, up: 0.8,
                                   opened: wall(20.70), until: wall(21.50))
        b.stockAt = wall(21.32); b.stockCurl = 0.8; b.end = .stock
        var c = KleptonCatchWindow(source: .fist, lockHeld: 0.30, peak: 2.10, opened: wall(30.30), until: wall(31.10))
        c.end = .expired; c.endedAt = wall(31.10)
        var d = KleptonCatchWindow(source: .pinch, lockHeld: 0.26, peak: 1.65, towardHead: -0.1, up: 0.6,
                                   opened: wall(49.43), until: wall(50.23))
        d.assistedAt = wall(49.48); d.assistedCurl = 0.62; d.assistedHeld = 0.03; d.stockAt = wall(49.78)
        d.stockSettled = true; d.end = .assisted
        var boot = [(a, wall(11.50)), (b, wall(21.32)), (c, wall(31.11)), (d, wall(50.0))]
            .map { w, now in "\(at(now)) [catch] \(w.logLine(hand: 0, now: now))" }
        let miss = KleptonCatchAssist.Miss(opening: .init(source: .fist, lockHeld: 0.3, peak: 1.2, towardHead: -0.1, up: 0.2),
                                           why: .slow)
        boot.append("\(at(wall(45))) [catch] \(miss.logLine(hand: 0))")
        let events: [(String, Int, Double)] = [("grabbity_glove_pull", 1, 10.00), ("grabbity_glove_catch", 1, 10.60),
            ("grabbity_glove_pull", 2, 20.40), ("grabbity_glove_catch", 2, 21.35), ("grabbity_glove_pull", 3, 30.20),
            ("grabbity_glove_pull", 4, 40.40), ("grabbity_glove_pull", 5, 40.90), ("grabbity_glove_catch", 3, 41.30)]
        let tick: [(String, Int, Double)] = (0..<60).map { ("fixture_tick", $0 + 1, 1.0 + Double($0) * 0.383) }
        let tock: [(String, Int, Double)] = (0..<34).map { ("fixture_tock", $0 + 1, 25.3 + Double($0) * 0.557) }
        let ticks = tick + tock
        let console = (events + ticks).sorted { $0.2 < $1.2 }.flatMap { e, n, g in
            Array(repeating: String(format: "10/21 12:00:%02d KLPLAY event=%@ count=%d time=%.4f", Int(wall(g)), e, n, g),
                  count: 2)
        }
        let truth = events.map { e, _, g in String(format: "%@ %.4f", e, wall(g)) }
        return (boot, console, truth)
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else { print("usage: hand_profile <packages folder> [fixture folder]"); exit(2) }
        legacyConstants()
        layering(URL(fileURLWithPath: args[1]))
        fallout4vr(URL(fileURLWithPath: args[1]))
        gestureTable()
        gunCurl()
        gunCurlHold()
        poseFilter()
        let summaryLines = summary()
        if args.count > 2 {
            // The lines as KleptonControllers logs them (NSLog's prefix), for the scorecard's own check.
            let folder = URL(fileURLWithPath: args[2])
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = "2026-10-21 12:00:00.000 KleptonAlyx[1:2]"
            let all = Set(Profile.Helper.allCases)
            var log = [
                "\(stamp) [hands] trigger mode=pinch",
                "\(stamp) [hands] \(Profile.alyx.logLine(source: "packaged", built: all, gunCurl: true, teleport: true, catchAssist: true))",
            ]
            log += summaryLines.map { "2026-10-21 12:00:31.000 KleptonAlyx[1:2] [hands] summary \($0)" }
            let catches = catchFixture()
            log += catches.boot
            try (log.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("klepton-boot.log"),
                                                         atomically: true, encoding: .utf8)
            try (catches.console.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("console.log"),
                                                                       atomically: true, encoding: .utf8)
            try (catches.truth.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("catch-truth.txt"),
                                                                     atomically: true, encoding: .utf8)
            // The same session with the catch assist switched off (airlock.catchAssist false): --baseline refuses it.
            let catchOff = "\(stamp) [hands] trigger mode=pinch\n" + "\(stamp) [hands] "
                + Profile.alyx.applyingCatchSwitch(false).logLine(source: "packaged", built: all, gunCurl: true,
                                                                  teleport: true, catchAssist: false) + "\n"
            try catchOff.write(to: folder.appendingPathComponent("catch-off.log"), atomically: true, encoding: .utf8)
            var other = Profile.genericShooter.logLine(source: "toggle", built: all, gunCurl: true, teleport: true,
                                                       catchAssist: false)
            other = "\(stamp) [hands] \(other)\n"
            try other.write(to: folder.appendingPathComponent("other-profile.log"), atomically: true, encoding: .utf8)
            // The same profile and sha, but the player's Fire switch off: what ran differs, so --baseline refuses.
            let fireOff = "\(stamp) [hands] trigger mode=pinch\n"
                + "\(stamp) [hands] \(Profile.alyx.logLine(source: "packaged", built: all, gunCurl: false, teleport: true, catchAssist: true))\n"
            try fireOff.write(to: folder.appendingPathComponent("fire-off.log"), atomically: true, encoding: .utf8)
            // Alyx's sha without the launcher's helpers (a build without KL_ALYX_LAUNCHER, before .generic): refused too.
            let bare = "\(stamp) [hands] trigger mode=pinch\n"
                + "\(stamp) [hands] \(Profile.alyx.logLine(source: "default", built: [], gunCurl: true, teleport: true, catchAssist: true))\n"
            try bare.write(to: folder.appendingPathComponent("no-helpers.log"), atomically: true, encoding: .utf8)
            try gunCurlRows(folder)
            print("fixture: \(folder.path) (alyx sha \(Profile.alyx.sha), _default-shooter sha \(Profile.genericShooter.sha))")
        }
        print("\(checks) hand-profile checks; \(failures) failures. Host geometry and data only.")
        if failures > 0 { exit(1) }
    }
}
