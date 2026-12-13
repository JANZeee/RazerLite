import SwiftUI

/// Lightweight, generic vector illustrations; these do not depict measured lighting or device state.
struct DeviceArtwork: View {
    let keyboard: Bool
    var color: Color = RazerTheme.green
    var brightness: Double = 0.75
    var rainbow = false
    var straight = false

    var body: some View {
        ZStack {
            Ellipse().fill(RadialGradient(colors: [color.opacity(0.19 * brightness), .clear],
                                          center: .center, startRadius: 8, endRadius: 112))
                .frame(width: 238, height: 84).offset(y: 34)
            if keyboard {
                KeyboardDrawing(color: color, brightness: brightness, rainbow: rainbow)
                    .frame(width: straight ? 328 : 262, height: straight ? 118 : 102)
                    .rotationEffect(.degrees(straight ? 0 : -8))
                    .shadow(color: .black.opacity(0.32), radius: 6, y: 6)
            } else {
                mouse.frame(width: 105, height: 162).rotationEffect(.degrees(-17))
            }
        }
        .frame(width: straight ? 348 : 286, height: straight ? 146 : 184)
        .accessibilityLabel(keyboard ? "键盘示意图" : "鼠标示意图")
    }

    private var mouse: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                MouseShape()
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(0.22), radius: 12, x: 0, y: 14)
                MouseShape().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                MouseShape().inset(by: 3).strokeBorder(Color.black.opacity(0.23), lineWidth: 1)
                HStack {
                    VStack(spacing: 3) {
                        Capsule().fill(.black.opacity(0.85)).frame(width: 4, height: 17)
                        Capsule().fill(.black.opacity(0.85)).frame(width: 4, height: 19)
                    }.offset(x: 1, y: 54)
                    Spacer()
                }
                Path { path in
                    path.move(to: CGPoint(x: geometry.size.width / 2, y: 4))
                    path.addLine(to: CGPoint(x: geometry.size.width / 2, y: 57))
                    path.move(to: CGPoint(x: 6, y: 61))
                    path.addQuadCurve(to: CGPoint(x: 99, y: 61), control: CGPoint(x: 53, y: 75))
                }.stroke(.black.opacity(0.42), lineWidth: 1)
                RoundedRectangle(cornerRadius: 4).fill(color.opacity(brightness))
                    .frame(width: 9, height: 23).offset(y: 19)
                    .overlay(alignment: .top) {
                        VStack(spacing: 3) {
                            ForEach(0..<4, id: \.self) { _ in Rectangle().fill(.black.opacity(0.3)).frame(width: 6, height: 1) }
                        }.offset(y: 23)
                    }
                Image(systemName: "chevron.up.2").font(.system(size: 15, weight: .bold))
                    .foregroundStyle(color.opacity(brightness * 0.8)).offset(y: 105)
            }
        }
    }
}

private struct MouseShape: InsettableShape {
    var insetAmount = 0.0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        return Path { path in
            path.move(to: point(0.5, 0))
            path.addCurve(to: point(0.97, 0.45), control1: point(0.86, -0.01), control2: point(0.97, 0.20))
            path.addCurve(to: point(0.87, 0.90), control1: point(1.02, 0.65), control2: point(1.01, 0.79))
            path.addCurve(to: point(0.13, 0.90), control1: point(0.71, 1.04), control2: point(0.29, 1.04))
            path.addCurve(to: point(0.03, 0.45), control1: point(-0.01, 0.79), control2: point(-0.02, 0.65))
            path.addCurve(to: point(0.5, 0), control1: point(0.03, 0.20), control2: point(0.14, -0.01))
            path.closeSubpath()
        }
    }
    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

private struct KeyboardDrawing: View {
    let color: Color
    let brightness: Double
    let rainbow: Bool

    // Generic compact layout. Wider modifiers and staggered rows stay legible at card size.
    private static let rows: [[CGFloat]] = [
        Array(repeating: 1, count: 16),
        Array(repeating: 1, count: 13) + [2, 1],
        [1.5] + Array(repeating: 1, count: 12) + [1.5, 1],
        [1.75] + Array(repeating: 1, count: 11) + [2.25, 1],
        [2.25] + Array(repeating: 1, count: 10) + [1.75, 1, 1],
        [1.25, 1.25, 1.25, 6.25, 1, 1, 1, 1, 1, 1]
    ]

    var body: some View {
        Canvas { context, size in
            let chassis = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            let outline = Path(roundedRect: chassis, cornerRadius: 8)
            let light = max(0, min(1, brightness))
            context.fill(outline, with: .linearGradient(Gradient(colors: [Color(white: 0.29), Color(white: 0.095)]),
                         startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            context.stroke(outline, with: .color(.white.opacity(0.21)), lineWidth: 1)
            let w = (size.width - 14) / 16
            let h = (size.height - 16) / 6
            let caps = Gradient(colors: [Color(white: 0.20), Color(white: 0.106)])
            for (row, widths) in Self.rows.enumerated() {
                var x: CGFloat = 7
                for width in widths {
                    let rect = CGRect(x: x, y: 7 + CGFloat(row) * h + (row > 0 ? 2 : 0),
                                      width: w * width, height: h).insetBy(dx: 1.15, dy: 1.15)
                    let tint = rainbow ? Color(hue: Double(rect.midX / size.width) * 0.84, saturation: 0.82, brightness: 1) : color
                    let key = Path(roundedRect: rect, cornerRadius: 2.6)
                    context.stroke(key, with: .color(tint.opacity(light * 0.8)), lineWidth: 1.9)
                    context.fill(key, with: .linearGradient(caps, startPoint: rect.origin,
                                 endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
                    let legend = CGRect(x: rect.midX - (width > 3 ? 12 : 1.75), y: rect.midY - 1,
                                        width: width > 3 ? 24 : 3.5, height: 1.9)
                    context.fill(Path(roundedRect: legend, cornerRadius: 0.85), with: .color(tint.opacity(light)))
                    x += w * width
                }
            }
        }.allowsHitTesting(false)
    }
}
