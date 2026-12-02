// Usage: swift tools/make_icon.swift packages/alyx/icon
// Airlock's logo as visionOS icon layers (back, middle, front) at 1024 px: a docking port seen head-on.
// Back: the bulkhead. Middle: the segmented docking ring, the ribbed collar and the hatch with its four
// bolts. Front: the frame's orange lights and a hazard tab, which float above the ring for parallax.
import AppKit
import ImageIO

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let S = 1024.0
let c = CGPoint(x: S / 2, y: S / 2)

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
let panel = rgb(232, 234, 236), panelShade = rgb(200, 204, 209), steel = rgb(142, 149, 156)
let dark = rgb(46, 51, 57), darker = rgb(30, 34, 39)
let red = rgb(214, 74, 63), redShade = rgb(170, 54, 46)
let door = rgb(244, 245, 246), lamp = rgb(255, 122, 61)

func layer(_ name: String, opaque: Bool, draw: (CGContext) -> Void) {
    let g = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue)!
    draw(g)
    let dest = CGImageDestinationCreateWithURL(out.appendingPathComponent(name + ".png") as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, g.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

func rad(_ deg: Double) -> Double { deg * .pi / 180 }
func point(_ r: Double, _ deg: Double) -> CGPoint { CGPoint(x: c.x + cos(rad(deg)) * r, y: c.y + sin(rad(deg)) * r) }
func disk(_ r: Double) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

/// A ring segment between two radii and two angles (degrees, counterclockwise from 3 o'clock).
func sector(_ g: CGContext, _ r0: Double, _ r1: Double, _ a0: Double, _ a1: Double, _ color: CGColor) {
    let p = CGMutablePath()
    p.addArc(center: c, radius: r1, startAngle: rad(a0), endAngle: rad(a1), clockwise: false)
    p.addArc(center: c, radius: r0, startAngle: rad(a1), endAngle: rad(a0), clockwise: true)
    p.closeSubpath()
    g.addPath(p); g.setFillColor(color); g.fillPath()
}

func ribs(_ g: CGContext, _ r0: Double, _ r1: Double, every: Double, width: Double, _ color: CGColor) {
    g.setStrokeColor(color); g.setLineWidth(width); g.setLineCap(.butt)
    for a in stride(from: 0.0, to: 360, by: every) {
        g.move(to: point(r0, a)); g.addLine(to: point(r1, a))
    }
    g.strokePath()
}

// Back: the bulkhead around the port, light at the top and falling into shade, with the frame's beams.
layer("back", opaque: true) { g in
    let grad = CGGradient(colorsSpace: nil, colors: [rgb(214, 218, 222), rgb(150, 157, 164)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
    // Beams radiating out from the ring, as in a docking bay's frame.
    for a in stride(from: 22.5, to: 360, by: 45) {
        g.saveGState()
        g.translateBy(x: c.x, y: c.y); g.rotate(by: rad(a))
        g.setFillColor(rgb(120, 127, 135))
        g.fill(CGRect(x: 440, y: -26, width: 200, height: 52))
        g.setFillColor(rgb(236, 238, 240, 0.6))
        g.fill(CGRect(x: 440, y: 14, width: 200, height: 8))
        g.restoreGState()
    }
    g.setStrokeColor(rgb(110, 117, 125, 0.55)); g.setLineWidth(10)
    g.strokeEllipse(in: disk(470))
}

// Middle: the port itself.
layer("middle", opaque: false) { g in
    // Outer docking ring: pale panels with seams, two coral-red sectors low on each side and a small one up top.
    sector(g, 330, 452, 0, 360, panel)
    ribs(g, 330, 452, every: 7.5, width: 3, panelShade)
    for (a0, a1) in [(196.0, 252.0), (288.0, 344.0), (32.0, 58.0)] {
        sector(g, 330, 452, a0, a1, red)
        sector(g, 330, 346, a0, a1, redShade)
        ribs(g, 346, 452, every: 7.5, width: 3, CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.12))
        // the seams were painted over the panel above; keep the red sector's edges crisp
        g.setStrokeColor(redShade); g.setLineWidth(4)
        for a in [a0, a1] { g.move(to: point(330, a)); g.addLine(to: point(452, a)) }
        g.strokePath()
    }
    g.setStrokeColor(steel); g.setLineWidth(8)
    g.strokeEllipse(in: disk(452)); g.strokeEllipse(in: disk(330))
    // The ribbed collar: dark, with dense radial fins catching light.
    sector(g, 248, 326, 0, 360, dark)
    ribs(g, 252, 322, every: 4, width: 6, rgb(92, 99, 107))
    g.setStrokeColor(darker); g.setLineWidth(10); g.strokeEllipse(in: disk(248))
    // The hatch: a white door, shaded toward the bottom, with four round bolts in a square.
    g.saveGState()
    g.addEllipse(in: disk(243)); g.clip()
    let doorGrad = CGGradient(colorsSpace: nil, colors: [door, rgb(206, 210, 214)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(doorGrad, start: CGPoint(x: c.x, y: c.y + 243), end: CGPoint(x: c.x, y: c.y - 243), options: [])
    // The seam between the hatch's two leaves.
    g.setStrokeColor(rgb(176, 181, 187)); g.setLineWidth(6)
    g.move(to: CGPoint(x: c.x, y: c.y - 243)); g.addLine(to: CGPoint(x: c.x, y: c.y + 243)); g.strokePath()
    g.restoreGState()
    for (dx, dy) in [(-1.0, 1.0), (1.0, 1.0), (-1.0, -1.0), (1.0, -1.0)] {
        let p = CGPoint(x: c.x + dx * 92, y: c.y + dy * 92)
        g.setFillColor(rgb(70, 76, 83)); g.fillEllipse(in: CGRect(x: p.x - 54, y: p.y - 54, width: 108, height: 108))
        g.setFillColor(darker); g.fillEllipse(in: CGRect(x: p.x - 40, y: p.y - 40, width: 80, height: 80))
        g.setFillColor(rgb(110, 117, 125)); g.fillEllipse(in: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28))
    }
}

// Front: orange frame lights and a hazard-striped tab.
layer("front", opaque: false) { g in
    for a in [150.0, 30.0, 270.0 + 38, 270.0 - 38] {
        let p = point(486, a)
        g.saveGState()
        g.setShadow(offset: .zero, blur: 34, color: lamp)
        g.translateBy(x: p.x, y: p.y); g.rotate(by: rad(a - 90))
        let lampRect = CGRect(x: -26, y: -9, width: 52, height: 18)
        g.addPath(CGPath(roundedRect: lampRect, cornerWidth: 9, cornerHeight: 9, transform: nil))
        g.setFillColor(lamp); g.fillPath()
        g.setShadow(offset: .zero, blur: 0, color: nil)
        g.addPath(CGPath(roundedRect: lampRect.insetBy(dx: 10, dy: 5), cornerWidth: 4, cornerHeight: 4, transform: nil))
        g.setFillColor(rgb(255, 214, 180)); g.fillPath()
        g.restoreGState()
    }
    // Hazard tab at the top of the ring: red and white diagonal stripes.
    let tab = CGRect(x: c.x - 70, y: c.y + 352, width: 140, height: 46)
    g.saveGState()
    g.addPath(CGPath(roundedRect: tab, cornerWidth: 10, cornerHeight: 10, transform: nil)); g.clip()
    g.setFillColor(panel); g.fill(tab)
    g.setFillColor(red)
    for x in stride(from: tab.minX - 60, to: tab.maxX + 60, by: 36) {
        g.move(to: CGPoint(x: x, y: tab.minY)); g.addLine(to: CGPoint(x: x + 18, y: tab.minY))
        g.addLine(to: CGPoint(x: x + 18 + 46, y: tab.maxY)); g.addLine(to: CGPoint(x: x + 46, y: tab.maxY))
        g.closePath()
    }
    g.fillPath()
    g.restoreGState()
}
print("logo layers written")
