import SwiftUI

/// The same folded R as Brand/TailRove.svg. Keep the tile legible down to 16 points.
struct TailRoveMark: View {
    // A one-point gap keeps the ribbon fold visible without the Dock icon's colors.
    static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(gray: 0, alpha: 1)
            context.move(to: CGPoint(x: 1, y: 17))
            context.addLine(to: CGPoint(x: 5.5, y: 4))
            context.addLine(to: CGPoint(x: 2.6, y: 4))
            context.addLine(to: CGPoint(x: 3.15, y: 2.55))
            context.addQuadCurve(to: CGPoint(x: 5.5, y: 1), control: CGPoint(x: 3.69, y: 1))
            context.addLine(to: CGPoint(x: 12.3, y: 1))
            context.addCurve(to: CGPoint(x: 13.59, y: 10.86),
                             control1: CGPoint(x: 18.85, y: 1), control2: CGPoint(x: 19.35, y: 8.55))
            context.addLine(to: CGPoint(x: 7.7, y: 13.1))
            context.addLine(to: CGPoint(x: 8.94, y: 9.51))
            context.addLine(to: CGPoint(x: 12.01, y: 8.34))
            context.addCurve(to: CGPoint(x: 11.8, y: 4),
                             control1: CGPoint(x: 14.49, y: 7.39), control2: CGPoint(x: 14.4, y: 4))
            context.addLine(to: CGPoint(x: 9.3, y: 4))
            context.addLine(to: CGPoint(x: 5.5, y: 15))
            context.addQuadCurve(to: CGPoint(x: 2.89, y: 17), control: CGPoint(x: 4.8, y: 17))
            context.closePath()

            context.move(to: CGPoint(x: 9.86, y: 13.54))
            context.addLine(to: CGPoint(x: 13.5, y: 12.15))
            context.addLine(to: CGPoint(x: 16.9, y: 17))
            context.addLine(to: CGPoint(x: 13.46, y: 17))
            context.addQuadCurve(to: CGPoint(x: 11.19, y: 15.65), control: CGPoint(x: 12, y: 17))
            context.closePath()
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 256
            context.translateBy(x: (size.width - 256 * scale) / 2, y: (size.height - 256 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            func color(_ hex: Int) -> Color {
                Color(.sRGB, red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                      blue: Double(hex & 255) / 255)
            }
            #if PUBLIC_RELEASE
            let background = [color(0x43284F), color(0x180F28)]
            let ribbon = [color(0xB62763), color(0xFF6786)]
            let face = (top: color(0xFFF1BB), middle: color(0xFFAF61), end: color(0xFF6758))
            #else
            // Cool colors distinguish local builds in the Dock and app switcher.
            let background = [color(0x114C69), color(0x061932)]
            let ribbon = [color(0x2851BB), color(0x539EFF)]
            let face = (top: color(0xC4FFF1), middle: color(0x38EFDA), end: color(0x20C6FF))
            #endif
            let tile = Path(roundedRect: CGRect(x: 0, y: 0, width: 256, height: 256), cornerRadius: 62)
            context.fill(tile, with: .linearGradient(Gradient(colors: background),
                startPoint: .zero, endPoint: CGPoint(x: 102, y: 256)))
            var fold = Path()
            fold.move(to: CGPoint(x: 98, y: 134))
            fold.addLine(to: CGPoint(x: 145, y: 117))
            fold.addLine(to: CGPoint(x: 204, y: 206))
            fold.addLine(to: CGPoint(x: 169, y: 206))
            fold.addQuadCurve(to: CGPoint(x: 146, y: 194), control: CGPoint(x: 154, y: 206))
            fold.closeSubpath()
            context.fill(fold, with: .linearGradient(Gradient(colors: ribbon),
                startPoint: CGPoint(x: 98, y: 117), endPoint: CGPoint(x: 193, y: 170)))
            var wing = Path()
            wing.move(to: CGPoint(x: 42, y: 206))
            wing.addLine(to: CGPoint(x: 88, y: 77))
            wing.addLine(to: CGPoint(x: 59, y: 77))
            wing.addLine(to: CGPoint(x: 65, y: 61))
            wing.addQuadCurve(to: CGPoint(x: 88, y: 47), control: CGPoint(x: 70, y: 47))
            wing.addLine(to: CGPoint(x: 156, y: 47))
            wing.addCurve(to: CGPoint(x: 170, y: 146), control1: CGPoint(x: 222, y: 47), control2: CGPoint(x: 228, y: 123))
            wing.addLine(to: CGPoint(x: 110, y: 169))
            wing.addLine(to: CGPoint(x: 123, y: 132))
            wing.addLine(to: CGPoint(x: 154, y: 120))
            wing.addCurve(to: CGPoint(x: 151, y: 77), control1: CGPoint(x: 178, y: 111), control2: CGPoint(x: 177, y: 77))
            wing.addLine(to: CGPoint(x: 127, y: 77))
            wing.addLine(to: CGPoint(x: 88, y: 186))
            wing.addQuadCurve(to: CGPoint(x: 62, y: 206), control: CGPoint(x: 81, y: 206))
            wing.closeSubpath()
            context.fill(wing, with: .linearGradient(Gradient(stops: [
                .init(color: face.top, location: 0), .init(color: face.middle, location: 0.58),
                .init(color: face.end, location: 1)
            ]), startPoint: CGPoint(x: 42, y: 47), endPoint: CGPoint(x: 194, y: 174)))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct DisplayArt: View {
    var body: some View {
        TailRoveMark().frame(width: 124, height: 124)
            .shadow(color: .black.opacity(0.16), radius: 6, y: 4)
            .frame(width: 220, height: 147)
    }
}
