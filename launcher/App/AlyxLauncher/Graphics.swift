import Foundation

/// How hard the game works the GPU. Measured on the M2 headset (Build 92, 17 minutes): the game needed 25-36 ms of GPU a
/// frame at Glovebox's settings (2784x2208 per eye, 4x MSAA, SSAO and bloom on), so it ran at 26-41 fps against its
/// 45 fps target, and the heat then halved the display rate after about 11 minutes. Picked in Settings, applied at Play:
/// the game reads the eye size from the env when its VR runtime starts, and MSAA, SSAO and bloom from its own fidelity
/// table (hlvr/vr_fidelity_levels_override.csv) when it starts. The pixel count follows Glovebox's rule: multiples of
/// 96, at the display's aspect.
enum GraphicsPreset: String, CaseIterable, Identifiable {
    case quality, balanced, performance
    var id: String { rawValue }

    static let preferenceKey = "airlock.graphics"
    static var chosen: GraphicsPreset {
        GraphicsPreset(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .balanced
    }

    var title: String {
        switch self {
        case .quality: return "Quality"
        case .balanced: return "Balanced"
        case .performance: return "Performance"
        }
    }

    var blurb: String {
        switch self {
        case .quality: return "Glovebox's original look. Sharpest, but the M2 can't hold full speed."
        case .balanced: return "A third fewer pixels, no SSAO. Smooth, still crisp."
        case .performance: return "Also 2x MSAA and no bloom. Fastest and coolest; softer edges."
        }
    }

    /// Per-eye render size (multiples of 96, aspect 1.26 like the display).
    var eyeSize: (Int, Int) {
        self == .quality ? (2784, 2208) : (2304, 1824)
    }
    var msaa: Int { self == .performance ? 2 : 4 }
    var ssao: Bool { self == .quality }
    var bloom: Bool { self != .performance }

    /// The fidelity table: the bundled one's single fixed level with this preset's MSAA, SSAO and bloom; every other
    /// column exactly as Glovebox shipped it (render scale 1.0, spotlight shadows off, sun cascade 3).
    var fidelityTable: String {
        """
        hlvr,default,vr_msaa,vr_render_target_scale,min_gpu_memory,min_width,min_height,r_ssao,r_post_bloom,sc_disable_spotlight_shadows,r_high_quality_shadows,vr_single_light_fast_path_sun_cascade_0_texels_per_world,vr_single_light_fast_path_sun_cascade_1_texels_per_world,
        0,1,\(msaa),1.0,,,,\(ssao ? 1 : 0),\(bloom ? 1 : 0),1,0,3,0,
        end,,,,,,,,,,,,,

        """
    }

    /// Called by the game's boot thread right after kl_app_configure (the bundled env file and the game's files are in
    /// place) and before kl_app_boot, beside AirlockInput.applyToGame.
    static func applyToGame() {
        let preset = chosen
        let (w, h) = preset.eyeSize
        setenv("KLVR_EYE_SIZE", "\(w),\(h)", 1)
        if let args = getenv("KL_ALYX_PROFILE_ARGS").map({ String(cString: $0) }) {
            // Build 96: SSAO, bloom and spotlight shadows on the command line too, like MSAA. The game reads the
            // fidelity table below but did not apply its columns: Build 95's KLTAB read-back (alyx-convars.lua) showed
            // r_ssao=1 and spotlight shadows on under Balanced, with the table on the headset saying 0 and 1. Quality
            // keeps what the game really ran with, which is Glovebox's look.
            var fixed = args.replacingOccurrences(of: #"\+vr_msaa \d+"#, with: "+vr_msaa \(preset.msaa)",
                                                  options: .regularExpression)
            if preset != .quality {
                for (name, value) in [("r_ssao", preset.ssao ? 1 : 0), ("r_post_bloom", preset.bloom ? 1 : 0),
                                      ("sc_disable_spotlight_shadows", 1)] {
                    fixed = fixed.replacingOccurrences(of: #"\+\#(name) \d+"#, with: "", options: .regularExpression)
                    fixed += " +\(name) \(value)"
                }
            }
            setenv("KL_ALYX_PROFILE_ARGS", fixed, 1)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let table = docs.appendingPathComponent("alyx/assets/hlvr/vr_fidelity_levels_override.csv")
        if FileManager.default.fileExists(atPath: table.deletingLastPathComponent().path) {
            do { try preset.fidelityTable.write(to: table, atomically: true, encoding: .utf8) }
            catch { NSLog("[airlock] graphics: couldn't write the fidelity table: \(error)") }
        }
        let summary = "\(preset.rawValue) (\(w)x\(h) per eye, \(preset.msaa)x MSAA, "
            + "SSAO \(preset.ssao ? "on" : "off"), bloom \(preset.bloom ? "on" : "off"))"
        setenv("AIRLOCK_SESSION_GRAPHICS", summary, 1)   // for the boot log's header, which opens after this
        NSLog("[airlock] graphics for this session: \(summary)")
    }
}
