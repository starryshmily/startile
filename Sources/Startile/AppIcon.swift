import AppKit

enum AppIcon {
    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let canvas = NSSize(width: pixels, height: pixels)
                let image = NSImage(size: canvas, flipped: false) { rect in
                    let unit = rect.width / 100
                    let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 10 * unit, dy: 10 * unit),
                                            xRadius: 18 * unit, yRadius: 18 * unit)
                    NSGradient(starting: NSColor(red: 0.22, green: 0.47, blue: 0.93, alpha: 1),
                               ending: NSColor(red: 0.15, green: 0.21, blue: 0.58, alpha: 1))?.draw(in: tile, angle: -90)
                    NSColor.white.withAlphaComponent(0.93).setFill()
                    for block in [CGRect(x: 26, y: 55, width: 34, height: 19),
                                  CGRect(x: 66, y: 55, width: 9, height: 19),
                                  CGRect(x: 26, y: 26, width: 20, height: 23),
                                  CGRect(x: 52, y: 26, width: 23, height: 23)] {
                        let box = block.applying(CGAffineTransform(scaleX: unit, y: unit))
                        NSBezierPath(roundedRect: box, xRadius: 3 * unit, yRadius: 3 * unit).fill()
                    }
                    return true
                }
                guard let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            }
        }
    }
}


struct AppIconColor {
    let red: Double
    let green: Double
    let blue: Double

    func distance(to other: Self) -> Double {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }

    var prefersDarkText: Bool {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return luminance >= 0.179
    }

    @MainActor
    static func sample(_ icon: NSImage) -> AppIconColor? {
        let side = 32
        guard let context = iconBitmap(icon, side: side), let data = context.data else { return nil }

        struct Bucket {
            var weight = 0.0
            var red = 0.0
            var green = 0.0
            var blue = 0.0
        }
        var buckets = [Bucket](repeating: Bucket(), count: 512)
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        for offset in stride(from: 0, to: side * side * 4, by: 4) {
            let alpha = Double(bytes[offset + 3])
            guard alpha >= 160 else { continue }
            let red = Double(bytes[offset]) / alpha
            let green = Double(bytes[offset + 1]) / alpha
            let blue = Double(bytes[offset + 2]) / alpha
            let saturation = max(red, green, blue) - min(red, green, blue)
            let weight = alpha / 255 * (1 + 1.5 * saturation)
            let index = min(7, Int(red * 8)) * 64 + min(7, Int(green * 8)) * 8 + min(7, Int(blue * 8))
            buckets[index].weight += weight
            buckets[index].red += red * weight
            buckets[index].green += green * weight
            buckets[index].blue += blue * weight
        }
        guard let dominant = buckets.max(by: { $0.weight < $1.weight }), dominant.weight > 0 else { return nil }
        return AppIconColor(red: dominant.red / dominant.weight, green: dominant.green / dominant.weight,
                            blue: dominant.blue / dominant.weight)
    }
}


struct TileIconArtwork {
    let color: AppIconColor
    // An icon with a detected flat or softly shaded backplate removed.
    let foreground: NSImage?

    @MainActor
    static func make(_ icon: NSImage) -> Self? {
        if let artwork = removingBackplate(from: icon) { return artwork }
        return AppIconColor.sample(icon).map { Self(color: $0, foreground: nil) }
    }

    @MainActor
    private static func removingBackplate(from icon: NSImage) -> Self? {
        let side = 160
        guard let context = iconBitmap(icon, side: side), let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        func offset(_ x: Int, _ y: Int) -> Int { (y * side + x) * 4 }
        func color(at i: Int) -> AppIconColor {
            let alpha = Double(pixels[i + 3])
            return AppIconColor(red: Double(pixels[i]) / alpha, green: Double(pixels[i + 1]) / alpha,
                                blue: Double(pixels[i + 2]) / alpha)
        }

        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            for x in 0..<side where pixels[offset(x, y) + 3] >= 230 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        let width = maxX - minX, height = maxY - minY
        guard width >= side / 2, height >= side / 2 else { return nil }

        // Inspect both sides, where a rounded backplate is visible behind the central artwork.
        var edgeColors: [AppIconColor] = []
        for fx in [0.10, 0.15, 0.85, 0.90] {
            for step in 0...10 {
                let x = minX + Int(Double(width) * fx)
                let y = minY + Int(Double(height) * (0.28 + 0.046 * Double(step)))
                let i = offset(x, y)
                if pixels[i + 3] >= 230 { edgeColors.append(color(at: i)) }
            }
        }
        let clusters = edgeColors.map { seed in edgeColors.filter { $0.distance(to: seed) <= 0.11 } }
        guard let cluster = clusters.max(by: { $0.count < $1.count }), cluster.count >= 25 else { return nil }
        let count = Double(cluster.count)
        let plate = AppIconColor(red: cluster.reduce(0) { $0 + $1.red } / count,
                                 green: cluster.reduce(0) { $0 + $1.green } / count,
                                 blue: cluster.reduce(0) { $0 + $1.blue } / count)
        let spread = cluster.map { $0.distance(to: plate) }.sorted()
        let variation = spread[spread.count * 9 / 10]
        let saturation = max(plate.red, plate.green, plate.blue) - min(plate.red, plate.green, plate.blue)
        let neutral = saturation < 0.15
        let lower = min(0.13, max(neutral ? 0.033 : 0.043, variation + (neutral ? 0.013 : 0.025)))
        let upper = lower + (neutral ? 0.052 : 0.09)

        for y in 0..<side {
            for x in 0..<side {
                let i = offset(x, y)
                guard pixels[i + 3] > 0 else { continue }
                let dx = Double(min(x - minX, maxX - x)) / Double(width)
                let dy = Double(min(y - minY, maxY - y)) / Double(height)
                let edgeWeight = smooth((min(dx, dy) - 0.025) / 0.15)
                let colorWeight = smooth((color(at: i).distance(to: plate) - lower) / (upper - lower))
                let weight = edgeWeight * colorWeight
                for channel in 0..<4 {
                    pixels[i + channel] = UInt8((Double(pixels[i + channel]) * weight).rounded())
                }
            }
        }
        guard let image = context.makeImage() else { return nil }
        return Self(color: plate, foreground: NSImage(cgImage: image, size: NSSize(width: side, height: side)))
    }

    private static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

@MainActor
private func iconBitmap(_ icon: NSImage, side: Int) -> CGContext? {
    var bounds = CGRect(x: 0, y: 0, width: side, height: side)
    guard let image = icon.cgImage(forProposedRect: &bounds, context: nil, hints: nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
          context.data != nil else { return nil }
    context.interpolationQuality = .medium
    let canvas = CGRect(x: 0, y: 0, width: side, height: side)
    context.clear(canvas)
    context.draw(image, in: canvas)

    return context
}
