import AppKit
import SwiftUI

enum MuffleTheme {
    /// Warm bone/ivory canvas background (#F9F6EE)
    static let canvasBone = Color(red: 249.0 / 255.0, green: 246.0 / 255.0, blue: 238.0 / 255.0)
    /// Elevated soft-white card surface on top of #F9F6EE
    static let surfaceCard = Color.white.opacity(0.85)
    /// Signature electric blue from the Muffle logo dot (#027CFE)
    static let brandBlue = Color(red: 2.0 / 255.0, green: 124.0 / 255.0, blue: 254.0 / 255.0)
    /// Lighter electric sky highlight for gradients (#38A3FF)
    static let brandBlueLight = Color(red: 56.0 / 255.0, green: 163.0 / 255.0, blue: 255.0 / 255.0)
    /// Deep obsidian navy from the Muffle monogram (#0A111D)
    static let brandInk = Color(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0)
    /// Muted obsidian for secondary labels on #F9F6EE
    static let mutedInk = Color(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0).opacity(0.58)
    /// Soft amber for bypass / warnings
    static let brandAmber = Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0)
    /// Soft crimson for Stop action
    static let brandRed = Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0)

    static let cleanedMeterGradient = LinearGradient(
        colors: [brandBlue, brandBlueLight],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let inputMeterGradient = LinearGradient(
        colors: [Color.secondary.opacity(0.45), Color.secondary.opacity(0.75)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let bypassMeterGradient = LinearGradient(
        colors: [brandAmber.opacity(0.85), brandAmber],
        startPoint: .leading,
        endPoint: .trailing
    )
}

/// Exact vector geometry from `public/Frame 1.svg` (173 x 93 viewBox)
enum MuffleVectorPaths {
    static let viewBoxWidth: CGFloat = 173.0
    static let viewBoxHeight: CGFloat = 93.0

    static func monogramCGPath(in rect: CGRect) -> CGPath {
        let sx = rect.width / viewBoxWidth
        let sy = rect.height / viewBoxHeight
        let p = CGMutablePath()

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        p.move(to: pt(142.495, 49.4371))
        p.addCurve(to: pt(120.78, 73.7028), control1: pt(133.166, 54.1171), control2: pt(127.001, 65.9123))
        p.addCurve(to: pt(108.44, 89.4329), control1: pt(117.851, 77.3708), control2: pt(111.631, 86.7429))
        p.addCurve(to: pt(104.358, 91.4445), control1: pt(107.255, 90.4131), control2: pt(105.857, 91.1022))
        p.addCurve(to: pt(95.586, 89.8609), control1: pt(101.34, 92.1522), control2: pt(98.165, 91.5789))
        p.addCurve(to: pt(87.2839, 80.0138), control1: pt(92.7717, 87.9699), control2: pt(89.4798, 82.9086))
        p.addLine(to: pt(71.3824, 59.4012))
        p.addCurve(to: pt(60.6538, 46.158), control1: pt(69.0956, 56.4107), control2: pt(63.4026, 47.8639))
        p.addCurve(to: pt(49.7097, 58.4945), control1: pt(58.4521, 45.9696), control2: pt(51.3514, 56.3408))
        p.addLine(to: pt(34.0639, 78.8321))
        p.addCurve(to: pt(13.7584, 91.8219), control1: pt(28.3636, 86.3197), control2: pt(24.8909, 93.0006))
        p.addCurve(to: pt(2.65905, 67.6374), control1: pt(2.38288, 90.6178), control2: pt(-3.89935, 76.9209))
        p.addCurve(to: pt(12.3885, 54.8505), control1: pt(5.63323, 63.4273), control2: pt(9.18245, 59.0699))
        p.addLine(to: pt(35.0778, 25.3168))
        p.addCurve(to: pt(53.1999, 2.22131), control1: pt(40.9923, 17.6658), control2: pt(46.7246, 9.30185))
        p.addCurve(to: pt(68.2843, 2.90414), control1: pt(56.4442, -0.715276), control2: pt(65.39, -0.812857))
        p.addCurve(to: pt(101.984, 47.2175), control1: pt(79.1286, 16.8321), control2: pt(91.9643, 32.964))
        p.addCurve(to: pt(122.145, 20.5111), control1: pt(107.972, 38.3514), control2: pt(115.679, 29.1675))
        p.addCurve(to: pt(134.547, 4.87908), control1: pt(126.238, 15.4615), control2: pt(130.306, 9.7343))
        p.addCurve(to: pt(159.753, 7.8255), control1: pt(141.298, -2.84958), control2: pt(154.803, -1.04821))
        p.addCurve(to: pt(161.914, 16.5844), control1: pt(161.578, 11.0969), control2: pt(161.814, 13.0757))
        p.addCurve(to: pt(161.878, 26.5387), control1: pt(162.077, 19.6115), control2: pt(161.869, 23.4036))
        p.addCurve(to: pt(161.858, 48.0821), control1: pt(161.956, 33.7195), control2: pt(161.95, 40.9012))
        p.addCurve(to: pt(143.271, 49.0721), control1: pt(155.065, 45.5435), control2: pt(149.784, 46.1123))
        p.addCurve(to: pt(142.495, 49.4371), control1: pt(143.01, 49.1902), control2: pt(142.752, 49.3122))
        p.closeSubpath()
        return p
    }

    static func dotCGPath(in rect: CGRect) -> CGPath {
        let sx = rect.width / viewBoxWidth
        let sy = rect.height / viewBoxHeight
        let p = CGMutablePath()

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        p.move(to: pt(151.67, 56.178))
        p.addCurve(to: pt(171.924, 72.4981), control1: pt(161.758, 55.1347), control2: pt(170.801, 62.4208))
        p.addCurve(to: pt(155.758, 92.8732), control1: pt(173.047, 82.575), control2: pt(165.83, 91.6718))
        p.addCurve(to: pt(135.216, 76.5854), control1: pt(145.574, 94.0882), control2: pt(136.351, 86.7753))
        p.addCurve(to: pt(151.67, 56.178), control1: pt(134.08, 66.3958), control2: pt(141.468, 57.2332))
        p.closeSubpath()
        return p
    }
}

struct MuffleMonogramShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(MuffleVectorPaths.monogramCGPath(in: rect))
    }
}

struct MuffleDotShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(MuffleVectorPaths.dotCGPath(in: rect))
    }
}

struct MuffleLogoMark: View {
    var height: CGFloat = 20
    var dotColor: Color = MuffleTheme.brandBlue
    var monogramColor: Color = MuffleTheme.brandInk

    private var width: CGFloat {
        height * (MuffleVectorPaths.viewBoxWidth / MuffleVectorPaths.viewBoxHeight)
    }

    var body: some View {
        ZStack {
            MuffleMonogramShape()
                .fill(monogramColor)
            MuffleDotShape()
                .fill(dotColor)
        }
        .frame(width: width, height: height)
    }
}

/// Renders a crisp Retina NSImage of the Muffle vector logo for the macOS menu bar.
enum MuffleMenuBarIcon {
    static func makeImage(isActive: Bool, isDenoising: Bool, isMuted: Bool = false) -> NSImage {
        let ptHeight: CGFloat = 13.0
        let ptWidth: CGFloat = (ptHeight * (MuffleVectorPaths.viewBoxWidth / MuffleVectorPaths.viewBoxHeight)).rounded()
        let scale: CGFloat = 2.0
        let pxW = Int(ptWidth * scale)
        let pxH = Int(ptHeight * scale)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: NSSize(width: ptWidth, height: ptHeight))
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // Flip to top-left origin for SVG coordinates
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let rect = CGRect(x: 0, y: 0, width: ptWidth, height: ptHeight)
        let mPath = MuffleVectorPaths.monogramCGPath(in: rect)
        let dotPath = MuffleVectorPaths.dotCGPath(in: rect)

        if !isActive && !isMuted {
            // Template monochrome icon: macOS automatically adapts to light/dark menu bar
            ctx.addPath(mPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()

            ctx.addPath(dotPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.6))
            ctx.fillPath()
        } else {
            // Active or Muted state: crisp monogram + Blue (denoising), Amber (bypass), or Red (muted) dot
            let isDarkBar = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let mAlpha: CGFloat = isMuted ? 0.55 : 1.0
            let mColor = isDarkBar
                ? CGColor(red: 1, green: 1, blue: 1, alpha: mAlpha)
                : CGColor(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0, alpha: mAlpha)
            let dotColor: CGColor
            if isMuted {
                dotColor = CGColor(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0, alpha: 1)
            } else if isDenoising {
                dotColor = CGColor(red: 2.0 / 255.0, green: 124.0 / 255.0, blue: 254.0 / 255.0, alpha: 1)
            } else {
                dotColor = CGColor(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, alpha: 1)
            }

            ctx.addPath(mPath)
            ctx.setFillColor(mColor)
            ctx.fillPath()

            ctx.addPath(dotPath)
            ctx.setFillColor(dotColor)
            ctx.fillPath()

            if isMuted {
                ctx.setStrokeColor(CGColor(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0, alpha: 1))
                ctx.setLineWidth(1.8)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: 2.0, y: ptHeight - 1.5))
                ctx.addLine(to: CGPoint(x: ptWidth - 2.0, y: 1.5))
                ctx.strokePath()
            }
        }

        let image = NSImage(size: NSSize(width: ptWidth, height: ptHeight))
        if let cg = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: cg)
            rep.size = NSSize(width: ptWidth, height: ptHeight)
            image.addRepresentation(rep)
        }
        image.isTemplate = (!isActive && !isMuted)
        return image
    }
}
