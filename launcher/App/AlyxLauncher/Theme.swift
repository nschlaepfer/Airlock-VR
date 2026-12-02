import SwiftUI

/// Airlock's look, from its docking-port logo: charcoal bulkheads, pale hull panels, coral-red signal
/// panels and the frame's orange lights. Red is the brand and the thing to press (Play, the selection);
/// hull white is what's on and fine (ready, allowed, a lit controller); orange asks for the player's
/// attention. Everything here is drawn, not loaded: the headset build compiles this folder's Swift files
/// and nothing else (no asset catalog).
enum Brand {
    /// Coral red: the action, the selection, the brand.
    static let accent = Color(red: 0.84, green: 0.29, blue: 0.25)      // #d64a3f
    /// A shade under the accent, for gradients and pressed states.
    static let accentDeep = Color(red: 0.67, green: 0.21, blue: 0.18)  // #aa362e
    /// Hull white: ready, allowed, on.
    static let hull = Color(red: 0.91, green: 0.92, blue: 0.93)        // #e8eaec
    /// Steel, for quiet structure.
    static let steel = Color(red: 0.56, green: 0.58, blue: 0.61)       // #8e959c
    /// The frame's orange lights: needs the player, or might be possible (a candidate game).
    static let warm = Color(red: 1.0, green: 0.48, blue: 0.24)         // #ff7a3d
    /// Charcoal: the page behind the art.
    static let deep = Color(red: 0.09, green: 0.1, blue: 0.11)         // #16191d
}

/// The red-and-white diagonal tab from the logo's ring, as a small marker beside section titles.
struct HazardStripes: View {
    var width: CGFloat = 46
    var height: CGFloat = 14

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Brand.hull))
            var x = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height * 0.45, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height * 1.45, y: 0)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.closeSubpath()
                ctx.fill(p, with: .color(Brand.accent))
                x += size.height * 0.9
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Airlock's mark: a docking port seen head-on, as on the app icon. A pale ring with coral-red panels, a
/// dark ribbed collar, and the white hatch with its seam and four bolts.
struct AirlockMark: View {
    var size: CGFloat = 32

    static let hull = Color(red: 0.91, green: 0.92, blue: 0.93)       // #e8eaec
    static let signal = Color(red: 0.84, green: 0.29, blue: 0.25)     // #d64a3f
    static let charcoal = Color(red: 0.18, green: 0.2, blue: 0.22)    // #2e3339

    var body: some View {
        Canvas { ctx, box in
            let r = min(box.width, box.height) / 2
            let c = CGPoint(x: box.width / 2, y: box.height / 2)
            func disk(_ k: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r * k, y: c.y - r * k, width: 2 * r * k, height: 2 * r * k)) }
            // Angles as on the icon: counterclockwise from 3 o'clock, so negated for SwiftUI's y-down space.
            func band(_ k0: CGFloat, _ k1: CGFloat, _ a0: Double, _ a1: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: r * k1, startAngle: .degrees(-a0), endAngle: .degrees(-a1), clockwise: true)
                p.addArc(center: c, radius: r * k0, startAngle: .degrees(-a1), endAngle: .degrees(-a0), clockwise: false)
                p.closeSubpath()
                return p
            }
            ctx.fill(disk(1), with: .color(Self.hull))
            for (a0, a1) in [(196.0, 252.0), (288.0, 344.0), (32.0, 58.0)] {
                ctx.fill(band(0.73, 1, a0, a1), with: .color(Self.signal))
            }
            ctx.fill(disk(0.72), with: .color(Self.charcoal))
            ctx.fill(disk(0.54), with: .color(.white))
            var seam = Path()
            seam.move(to: CGPoint(x: c.x, y: c.y - r * 0.54)); seam.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.54))
            ctx.stroke(seam, with: .color(Color(white: 0.7)), lineWidth: max(0.75, r * 0.03))
            for (dx, dy) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] {
                let b = CGPoint(x: c.x + dx * r * 0.2, y: c.y + dy * r * 0.2)
                ctx.fill(Path(ellipseIn: CGRect(x: b.x - r * 0.12, y: b.y - r * 0.12, width: r * 0.24, height: r * 0.24)),
                         with: .color(Self.charcoal))
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r + 0.5, y: c.y - r + 0.5, width: 2 * r - 1, height: 2 * r - 1)),
                       with: .color(Color(white: 0.55)), lineWidth: max(0.75, r * 0.04))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Airlock's mark and name, on glass: the frame around the game.
struct AirlockChip: View {
    var body: some View {
        HStack(spacing: 10) {
            AirlockMark(size: 32)
            Text("Airlock").font(.title3.weight(.bold)).tracking(0.5)
        }
        .padding(.leading, 6).padding(.trailing, 18).padding(.vertical, 6)
        .glassBackgroundEffect()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Airlock")
    }
}

/// The game's name, with a small accent line over it saying where it runs.
struct GameTitle: View {
    let title: String
    var size: CGFloat = 56
    var eyebrow = "Native on Vision Pro"

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.12) {
            HStack(spacing: 8) {
                HazardStripes(width: 30, height: 10)
                Text(eyebrow.uppercased())
                    .font(.system(size: max(13, size * 0.24), weight: .bold))
                    .tracking(2.4)
                    .foregroundStyle(Brand.accent)
            }
            Text(title)
                .font(.system(size: size, weight: .heavy))
                .tracking(-size * 0.025)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .shadow(color: .black.opacity(0.55), radius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// The page's buttons: a coral-red pill with white words for the one thing to do, see-through glass for
/// the other. Both light up under the player's gaze.
struct PillButtonStyle: ButtonStyle {
    var prominent = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(prominent
                        ? AnyShapeStyle(LinearGradient(colors: [Brand.accentDeep, Brand.accent, Color(red: 0.92, green: 0.42, blue: 0.36)],
                                                       startPoint: .bottomLeading, endPoint: .topTrailing))
                        : AnyShapeStyle(Color.white.opacity(0.16)), in: .capsule)
            .contentShape(.hoverEffect, .capsule)
            .hoverEffect(.highlight)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Steam's library palette, adapted for glass on visionOS.
enum Steam {
    static let navy = Color(red: 0.09, green: 0.10, blue: 0.13)        // #171a21
}

/// The game's library art from Steam's CDN, as the Steam client shows it.
struct HeroArt: View {
    let url: URL
    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.6))) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            default:
                LinearGradient(colors: [Color(red: 0.2, green: 0.22, blue: 0.24), Brand.deep],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
    }
}

extension UInt64 {
    var bytes: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
}

/// "12 min left", "1 hr 5 min left", "Less than a minute left".
func timeLeftText(_ seconds: Double) -> String {
    if seconds < 60 { return "Less than a minute left" }
    let minutes = Int((seconds / 60).rounded(.up))
    if minutes < 60 { return "\(minutes) min left" }
    let h = minutes / 60, m = minutes % 60
    return m == 0 ? "\(h) hr left" : "\(h) hr \(m) min left"
}

/// The whole way to playing, for someone new: Sign in, Download, Play. It opens the sign-in card
/// and stays on the game's page until the first Play, so each hard part reads as one of three
/// short steps, and the done ones light up.
struct JourneySteps: View {
    /// 0 Sign in, 1 Download, 2 Play.
    let current: Int
    private static let steps = ["Sign in", "Download", "Play"]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Self.steps.indices, id: \.self) { i in
                if i > 0 {
                    Capsule()
                        .fill(i <= current ? Brand.accent.opacity(0.85) : Color.white.opacity(0.18))
                        .frame(minWidth: 12, maxWidth: .infinity)
                        .frame(height: 2)
                }
                step(i)
            }
        }
        .frame(height: 44)
        .animation(.spring(duration: 0.5), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of 3: \(Self.steps[current])")
    }

    private func step(_ i: Int) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(i <= current ? Brand.accent : Color.white.opacity(0.12))
                if i < current {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text("\(i + 1)").font(.subheadline.weight(.bold))
                        .foregroundStyle(i == current ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: 28, height: 28)
            Text(Self.steps[i])
                .font(.subheadline.weight(i == current ? .semibold : .medium))
                .foregroundStyle(i == current ? .primary : .secondary)
        }
        .fixedSize()
    }
}
