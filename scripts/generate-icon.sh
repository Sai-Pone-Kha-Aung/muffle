#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/MuffleApp/Resources"
OUT_ICNS="${OUT_DIR}/AppIcon.icns"
TMP_SWIFT="/tmp/gen_muffle_icon.swift"

mkdir -p "${OUT_DIR}"

cat << 'EOF' > "${TMP_SWIFT}"
import CoreGraphics
import Foundation
import ImageIO

func renderIconPNGData(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to top-left origin so SVG coordinates map directly
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // macOS Big Sur+ squircle inset (~9.5% margin)
    let inset = s * 0.095
    let tileRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = tileRect.width * 0.225
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.035,
        color: CGColor(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0, alpha: 0.24)
    )
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp off-white gradient tile matching the Muffle brand sheet
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.945, green: 0.968, blue: 0.996, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.minY),
            end: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            options: []
        )
    }

    // Subtle rim border
    ctx.addPath(tilePath)
    ctx.setStrokeColor(CGColor(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0, alpha: 0.09))
    ctx.setLineWidth(max(1.0, s * 0.006))
    ctx.strokePath()

    // Scale & center the 173x93 SVG monogram inside the tile
    let svgW: CGFloat = 173.0
    let svgH: CGFloat = 93.0
    let targetW = tileRect.width * 0.72
    let scale = targetW / svgW
    let targetH = svgH * scale
    let ox = tileRect.midX - targetW / 2.0
    let oy = tileRect.midY - targetH / 2.0

    ctx.translateBy(x: ox, y: oy)
    ctx.scaleBy(x: scale, y: scale)

    // Path 1: Obsidian Navy M (#0A111D)
    let mPath = CGMutablePath()
    mPath.move(to: CGPoint(x: 142.495, y: 49.4371))
    mPath.addCurve(to: CGPoint(x: 120.78, y: 73.7028), control1: CGPoint(x: 133.166, y: 54.1171), control2: CGPoint(x: 127.001, y: 65.9123))
    mPath.addCurve(to: CGPoint(x: 108.44, y: 89.4329), control1: CGPoint(x: 117.851, y: 77.3708), control2: CGPoint(x: 111.631, y: 86.7429))
    mPath.addCurve(to: CGPoint(x: 104.358, y: 91.4445), control1: CGPoint(x: 107.255, y: 90.4131), control2: CGPoint(x: 105.857, y: 91.1022))
    mPath.addCurve(to: CGPoint(x: 95.586, y: 89.8609), control1: CGPoint(x: 101.34, y: 92.1522), control2: CGPoint(x: 98.165, y: 91.5789))
    mPath.addCurve(to: CGPoint(x: 87.2839, y: 80.0138), control1: CGPoint(x: 92.7717, y: 87.9699), control2: CGPoint(x: 89.4798, y: 82.9086))
    mPath.addLine(to: CGPoint(x: 71.3824, y: 59.4012))
    mPath.addCurve(to: CGPoint(x: 60.6538, y: 46.158), control1: CGPoint(x: 69.0956, y: 56.4107), control2: CGPoint(x: 63.4026, y: 47.8639))
    mPath.addCurve(to: CGPoint(x: 49.7097, y: 58.4945), control1: CGPoint(x: 58.4521, y: 45.9696), control2: CGPoint(x: 51.3514, y: 56.3408))
    mPath.addLine(to: CGPoint(x: 34.0639, y: 78.8321))
    mPath.addCurve(to: CGPoint(x: 13.7584, y: 91.8219), control1: CGPoint(x: 28.3636, y: 86.3197), control2: CGPoint(x: 24.8909, y: 93.0006))
    mPath.addCurve(to: CGPoint(x: 2.65905, y: 67.6374), control1: CGPoint(x: 2.38288, y: 90.6178), control2: CGPoint(x: -3.89935, y: 76.9209))
    mPath.addCurve(to: CGPoint(x: 12.3885, y: 54.8505), control1: CGPoint(x: 5.63323, y: 63.4273), control2: CGPoint(x: 9.18245, y: 59.0699))
    mPath.addLine(to: CGPoint(x: 35.0778, y: 25.3168))
    mPath.addCurve(to: CGPoint(x: 53.1999, y: 2.22131), control1: CGPoint(x: 40.9923, y: 17.6658), control2: CGPoint(x: 46.7246, y: 9.30185))
    mPath.addCurve(to: CGPoint(x: 68.2843, y: 2.90414), control1: CGPoint(x: 56.4442, y: -0.715276), control2: CGPoint(x: 65.39, y: -0.812857))
    mPath.addCurve(to: CGPoint(x: 101.984, y: 47.2175), control1: CGPoint(x: 79.1286, y: 16.8321), control2: CGPoint(x: 91.9643, y: 32.964))
    mPath.addCurve(to: CGPoint(x: 122.145, y: 20.5111), control1: CGPoint(x: 107.972, y: 38.3514), control2: CGPoint(x: 115.679, y: 29.1675))
    mPath.addCurve(to: CGPoint(x: 134.547, y: 4.87908), control1: CGPoint(x: 126.238, y: 15.4615), control2: CGPoint(x: 130.306, y: 9.7343))
    mPath.addCurve(to: CGPoint(x: 159.753, y: 7.8255), control1: CGPoint(x: 141.298, y: -2.84958), control2: CGPoint(x: 154.803, y: -1.04821))
    mPath.addCurve(to: CGPoint(x: 161.914, y: 16.5844), control1: CGPoint(x: 161.578, y: 11.0969), control2: CGPoint(x: 161.814, y: 13.0757))
    mPath.addCurve(to: CGPoint(x: 161.878, y: 26.5387), control1: CGPoint(x: 162.077, y: 19.6115), control2: CGPoint(x: 161.869, y: 23.4036))
    mPath.addCurve(to: CGPoint(x: 161.858, y: 48.0821), control1: CGPoint(x: 161.956, y: 33.7195), control2: CGPoint(x: 161.95, y: 40.9012))
    mPath.addCurve(to: CGPoint(x: 143.271, y: 49.0721), control1: CGPoint(x: 155.065, y: 45.5435), control2: CGPoint(x: 149.784, y: 46.1123))
    mPath.addCurve(to: CGPoint(x: 142.495, y: 49.4371), control1: CGPoint(x: 143.01, y: 49.1902), control2: CGPoint(x: 142.752, y: 49.3122))
    mPath.closeSubpath()

    ctx.addPath(mPath)
    ctx.setFillColor(CGColor(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 29.0 / 255.0, alpha: 1.0))
    ctx.fillPath()

    // Path 2: Electric Blue Dot (#027CFE)
    let dotPath = CGMutablePath()
    dotPath.move(to: CGPoint(x: 151.67, y: 56.178))
    dotPath.addCurve(to: CGPoint(x: 171.924, y: 72.4981), control1: CGPoint(x: 161.758, y: 55.1347), control2: CGPoint(x: 170.801, y: 62.4208))
    dotPath.addCurve(to: CGPoint(x: 155.758, y: 92.8732), control1: CGPoint(x: 173.047, y: 82.575), control2: CGPoint(x: 165.83, y: 91.6718))
    dotPath.addCurve(to: CGPoint(x: 135.216, y: 76.5854), control1: CGPoint(x: 145.574, y: 94.0882), control2: CGPoint(x: 136.351, y: 86.7753))
    dotPath.addCurve(to: CGPoint(x: 151.67, y: 56.178), control1: CGPoint(x: 134.08, y: 66.3958), control2: CGPoint(x: 141.468, y: 57.2332))
    dotPath.closeSubpath()

    ctx.addPath(dotPath)
    ctx.setFillColor(CGColor(red: 2.0 / 255.0, green: 124.0 / 255.0, blue: 254.0 / 255.0, alpha: 1.0))
    ctx.fillPath()

    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { fatalError("Failed to make CGImage") }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil) else {
        fatalError("Failed to create CGImageDestination")
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to encode PNG")
    }
    return mutableData as Data
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

// Standard Apple ICNS PNG chunk types covering 1x and @2x Retina up to 1024px
let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512),
]

var body = Data()
var cache: [Int: Data] = [:]

for (fourCC, px) in chunks {
    let png = cache[px] ?? {
        let d = renderIconPNGData(size: px)
        cache[px] = d
        return d
    }()
    body.append(contentsOf: fourCC.utf8)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

let outPath = CommandLine.arguments[1]
try! icns.write(to: URL(fileURLWithPath: outPath))
EOF

DEVELOPER_DIR=/Library/Developer/CommandLineTools \
CLANG_MODULE_CACHE_PATH=/tmp/muffle-clang-cache \
swift "${TMP_SWIFT}" "${OUT_ICNS}"

rm -f "${TMP_SWIFT}"
echo "Generated ${OUT_ICNS}"
