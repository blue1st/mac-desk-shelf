#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

SOURCE_PNG="${1:-${ROOT_DIR}/Assets/AppIconSource.png}"
OUTPUT_PNG="${ROOT_DIR}/Assets/AppIcon.png"
OUTPUT_ICNS="${ROOT_DIR}/Assets/AppIcon.icns"

if [[ ! -f "${SOURCE_PNG}" ]]; then
    echo "Error: Source icon image not found at ${SOURCE_PNG}" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/deskshelf-icon.XXXXXX")"
cleanup() {
    rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

ICONSET_DIR="${WORK_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

echo "==> Rendering macOS squircle icon from ${SOURCE_PNG}..."

swift - "${SOURCE_PNG}" "${OUTPUT_PNG}" "${ICONSET_DIR}" << 'SWIFT'
import Foundation
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: swift - <source.png> <output_1024.png> <iconset_dir>\n", stderr)
    exit(1)
}

let sourceURL = URL(fileURLWithPath: args[1])
let outputPNGURL = URL(fileURLWithPath: args[2])
let iconsetDirURL = URL(fileURLWithPath: args[3])

guard let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let sourceImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
    fputs("Error: Could not load source image at \(sourceURL.path)\n", stderr)
    exit(1)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let canvasSize: CGFloat = 1024

// Apple macOS HIG icon grid: 824x824 continuous squircle centered on 1024x1024 canvas
let iconSize: CGFloat = 824
let inset: CGFloat = (canvasSize - iconSize) / 2.0
let iconRect = CGRect(x: inset, y: inset, width: iconSize, height: iconSize)
let cornerRadius: CGFloat = iconSize * 0.2237

// Exact Apple continuous squircle CGPath via SwiftUI RoundedRectangle
let squirclePath = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    .path(in: iconRect)
    .cgPath

guard let ctx = CGContext(
    data: nil,
    width: Int(canvasSize),
    height: Int(canvasSize),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Error: Failed to create CGContext\n", stderr)
    exit(1)
}

ctx.interpolationQuality = .high
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// 1. Subtle macOS HIG downward drop shadow behind the squircle
ctx.saveGState()
ctx.setShadow(
    offset: CGSize(width: 0, height: -12),
    blur: 24,
    color: CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, 0.34])!
)
ctx.addPath(squirclePath)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.08, 0.10, 0.20, 1.0])!)
ctx.fillPath()
ctx.restoreGState()

// 2. Clipped icon artwork inside the continuous squircle
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()

// Slight 1.03x zoom into source artwork so the shelf sits with crisp, generous balance inside the squircle
let zoom: CGFloat = 1.03
let drawSize = iconSize * zoom
let drawOrigin = inset - (drawSize - iconSize) / 2.0
ctx.draw(sourceImage, in: CGRect(x: drawOrigin, y: drawOrigin, width: drawSize, height: drawSize))

// 3. Delicate glass specular rim highlight around the inner edge of the squircle
let rimRect = iconRect.insetBy(dx: 1.5, dy: 1.5)
let rimPath = RoundedRectangle(cornerRadius: cornerRadius - 1.5, style: .continuous)
    .path(in: rimRect)
    .cgPath

ctx.saveGState()
ctx.addPath(rimPath)
ctx.setLineWidth(3.0)
ctx.replacePathWithStrokedPath()
ctx.clip()

let rimColors = [
    CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.30])!,
    CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.10])!,
    CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.04])!
] as CFArray
if let rimGradient = CGGradient(colorsSpace: colorSpace, colors: rimColors, locations: [0.0, 0.45, 1.0]) {
    ctx.drawLinearGradient(
        rimGradient,
        start: CGPoint(x: canvasSize / 2, y: iconRect.maxY),
        end: CGPoint(x: canvasSize / 2, y: iconRect.minY),
        options: []
    )
}
ctx.restoreGState()
ctx.restoreGState()

guard let masterImage = ctx.makeImage() else {
    fputs("Error: Failed to render master icon image\n", stderr)
    exit(1)
}

func savePNG(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fputs("Error: Failed to create PNG destination \(url.path)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) {
        fputs("Error: Failed to write PNG \(url.path)\n", stderr)
        exit(1)
    }
}

func resize(_ image: CGImage, to size: Int) -> CGImage {
    if size == image.width && size == image.height {
        return image
    }
    guard let resizeCtx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fputs("Error: Failed to create resize context for size \(size)\n", stderr)
        exit(1)
    }
    resizeCtx.interpolationQuality = .high
    resizeCtx.setAllowsAntialiasing(true)
    resizeCtx.setShouldAntialias(true)
    resizeCtx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let scaled = resizeCtx.makeImage() else {
        fputs("Error: Failed to create scaled image for size \(size)\n", stderr)
        exit(1)
    }
    return scaled
}

// Write 1024x1024 master PNG
savePNG(masterImage, to: outputPNGURL)

// Write all required macOS .iconset sizes
let iconSizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in iconSizes {
    let scaled = resize(masterImage, to: px)
    savePNG(scaled, to: iconsetDirURL.appendingPathComponent(filename))
}
SWIFT

echo "==> Packaging ${OUTPUT_ICNS} with iconutil..."
iconutil -c icns "${ICONSET_DIR}" -o "${OUTPUT_ICNS}"

echo "==> Generated:"
ls -lh "${OUTPUT_PNG}" "${OUTPUT_ICNS}"
