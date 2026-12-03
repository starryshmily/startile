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

    @MainActor
    static func croppedForFolderPreview(_ icon: NSImage) -> NSImage {
        let side = 192
        guard let context = iconBitmap(icon, side: side), let data = context.data else { return icon }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var left = side, top = side, right = -1, bottom = -1
        // Use the visible artwork, excluding faint shadows in macOS icon padding.
        for y in 0..<side {
            for x in 0..<side where bytes[(y * side + x) * 4 + 3] >= 48 {
                left = min(left, x)
                top = min(top, y)
                right = max(right, x)
                bottom = max(bottom, y)
            }
        }
        guard left <= right, top <= bottom else { return icon }
        let bounds = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        let canvas = CGRect(x: 0, y: 0, width: side, height: side)
        let crop = bounds.insetBy(dx: -2, dy: -2).intersection(canvas)
        guard crop != canvas, let clipped = context.makeImage()?.cropping(to: crop) else { return icon }
        return NSImage(cgImage: clipped, size: crop.size)
    }


    private static func squareBackingBounds(_ bytes: UnsafeMutablePointer<UInt8>, side: Int,
                                            visible: (left: Int, top: Int, right: Int, bottom: Int)) -> CGRect? {
        var left = side, top = side, right = -1, bottom = -1
        var solid = 0
        for y in visible.top...visible.bottom {
            for x in visible.left...visible.right where bytes[(y * side + x) * 4 + 3] >= 235 {
                left = min(left, x)
                top = min(top, y)
                right = max(right, x)
                bottom = max(bottom, y)
                solid += 1
            }
        }
        let width = right - left + 1, height = bottom - top + 1
        guard min(width, height) >= side / 2,
              abs(width - height) <= max(width, height) / 12,
              abs(width - (visible.right - visible.left + 1)) <= 15,
              abs(height - (visible.bottom - visible.top + 1)) <= 15,
              Double(solid) >= Double(width * height) * 0.83 else { return nil }
        for y in [top + height / 10, bottom - height / 10] {
            let count = (left...right).count { bytes[(y * side + $0) * 4 + 3] >= 235 }
            guard Double(count) >= Double(width) * 0.72 else { return nil }
        }
        return CGRect(x: left, y: top, width: width, height: height)
    }

    @MainActor
    static func previewCornerRatio(_ icon: NSImage) -> CGFloat? {
        let side = 128
        guard let context = iconBitmap(icon, side: side), let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        guard let bounds = squareBackingBounds(bytes, side: side, visible: (0, 0, side - 1, side - 1)) else { return nil }
        let x = Int(bounds.minX), y = Int(bounds.minY)
        let limit = Int(min(bounds.width, bounds.height) / 2)
        guard let diagonal = (0..<limit).first(where: { bytes[((y + $0) * side + x + $0) * 4 + 3] >= 180 }) else { return nil }
        // At 45 degrees a circular arc is inset by radius × (1 − 1/√2).
        return CGFloat(diagonal) / CGFloat(side) / (1 - 1 / sqrt(2.0))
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
    let hasEdgeDetails: Bool

    private enum AccentPixel: UInt8 {
        case background, candidate, visited, detail
    }

    @MainActor
    static func make(_ icon: NSImage) -> Self? {
        if let artwork = removingBackplate(from: icon) { return artwork }
        return AppIconColor.sample(icon).map { Self(color: $0, foreground: nil, hasEdgeDetails: false) }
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

        let bounds = CGRect(x: minX, y: minY, width: width, height: height)
        if let artwork = removingCircularBackplate(context: context, pixels: pixels, side: side, bounds: bounds) {
            return artwork
        }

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

        var accents = [AccentPixel](repeating: .background, count: side * side)
        for index in accents.indices where pixels[index * 4 + 3] >= 208 {
            if color(at: index * 4).distance(to: plate) >= upper + 0.045 {
                accents[index] = .candidate
            }
        }
        let hasEdgeDetails = markEdgeDetails(in: &accents, side: side, bounds: bounds)

        for y in 0..<side {
            for x in 0..<side {
                let i = offset(x, y)
                guard pixels[i + 3] > 0 else { continue }
                let dx = Double(min(x - minX, maxX - x)) / Double(width)
                let dy = Double(min(y - minY, maxY - y)) / Double(height)
                let edgeWeight = smooth((min(dx, dy) - 0.025) / 0.15)
                let colorWeight = smooth((color(at: i).distance(to: plate) - lower) / (upper - lower))
                let protected = hasEdgeDetails && pixels[i + 3] >= 128
                    && containsDetail(in: accents, at: i / 4, side: side)
                let weight = protected ? 1 : edgeWeight * colorWeight
                for channel in 0..<4 {
                    pixels[i + channel] = UInt8((Double(pixels[i + channel]) * weight).rounded())
                }
            }
        }
        guard let image = context.makeImage() else { return nil }
        return Self(color: plate, foreground: NSImage(cgImage: image, size: NSSize(width: side, height: side)),
                    hasEdgeDetails: hasEdgeDetails)
    }

    private static func removingCircularBackplate(context: CGContext, pixels: UnsafeMutablePointer<UInt8>,
                                                  side: Int, bounds: CGRect) -> Self? {
        let diameter = min(bounds.width, bounds.height)
        guard max(bounds.width, bounds.height) <= diameter * 1.10 else { return nil }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let innerRadius = diameter * 0.37
        func sample(_ x: Int, _ y: Int) -> AppIconColor? {
            guard (0..<side).contains(x), (0..<side).contains(y) else { return nil }
            let i = (y * side + x) * 4
            let alpha = Double(pixels[i + 3])
            guard alpha >= 225 else { return nil }
            return AppIconColor(red: Double(pixels[i]) / alpha, green: Double(pixels[i + 1]) / alpha,
                                blue: Double(pixels[i + 2]) / alpha)
        }
        func saturation(_ color: AppIconColor) -> Double {
            max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue)
        }
        func mean(_ a: AppIconColor, _ b: AppIconColor) -> AppIconColor {
            AppIconColor(red: (a.red + b.red) / 2, green: (a.green + b.green) / 2, blue: (a.blue + b.blue) / 2)
        }
        // A colored circular medallion on a neutral or transparent backing.
        for step in 0..<8 {
            let angle = Double.pi * Double(step) / 4
            func onRing(_ radius: CGFloat) -> AppIconColor? {
                sample(Int((center.x + cos(angle) * radius).rounded()), Int((center.y + sin(angle) * radius).rounded()))
            }
            guard let inner = onRing(innerRadius), saturation(inner) >= 0.18 else { return nil }
            if let outer = onRing(diameter * 0.49), saturation(outer) > 0.13 { return nil }
        }
        var weights = [Double](repeating: 0, count: side * side)
        var kept = 0
        var outsideAccents = 0
        for y in Int(bounds.minY)...Int(bounds.maxY) {
            let dy = Double(y) - center.y
            let chord = sqrt(max(0, innerRadius * innerRadius - dy * dy))
            let plate = chord >= 3 ? sample(Int((center.x - chord).rounded()), y).flatMap { left in
                sample(Int((center.x + chord).rounded()), y).map { mean(left, $0) }
            } : nil
            for x in Int(bounds.minX)...Int(bounds.maxX) {
                let distance = hypot(Double(x) - center.x, dy)
                guard let color = sample(x, y) else { continue }
                if distance > diameter * 0.47, saturation(color) > 0.18 { outsideAccents += 1 }
                guard distance < innerRadius, let plate else { continue }
                let weight = smooth((color.distance(to: plate) - 0.075) / 0.15)
                    * smooth((innerRadius - distance) / (diameter * 0.07))
                weights[y * side + x] = weight
                if weight > 0.75 { kept += 1 }
            }
        }
        guard outsideAccents < 12, Double(kept) > diameter * diameter * 0.015,
              Double(kept) < diameter * diameter * 0.38,
              let left = sample(Int((center.x - innerRadius).rounded()), Int(center.y)),
              let right = sample(Int((center.x + innerRadius).rounded()), Int(center.y)) else { return nil }
        for (index, weight) in weights.enumerated() {
            for channel in 0..<4 {
                let i = index * 4 + channel
                pixels[i] = UInt8((Double(pixels[i]) * weight).rounded())
            }
        }
        guard let image = context.makeImage() else { return nil }
        return Self(color: mean(left, right), foreground: NSImage(cgImage: image, size: NSSize(width: side, height: side)),
                    hasEdgeDetails: false)
    }

    private static func markEdgeDetails(in accents: inout [AccentPixel], side: Int, bounds: CGRect) -> Bool {
        var found = false
        var component: [Int] = []
        for start in accents.indices where accents[start] == .candidate {
            component.removeAll(keepingCapacity: true)
            component.append(start)
            accents[start] = .visited
            var cursor = 0
            var left = start % side, right = left
            var bottom = start / side, top = bottom
            while cursor < component.count {
                let index = component[cursor]
                cursor += 1
                let x = index % side, y = index / side
                left = min(left, x)
                right = max(right, x)
                bottom = min(bottom, y)
                top = max(top, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                    guard (0..<side).contains(nx), (0..<side).contains(ny) else { continue }
                    let neighbor = ny * side + nx
                    guard accents[neighbor] == .candidate else { continue }
                    accents[neighbor] = .visited
                    component.append(neighbor)
                }
            }
            // A small accent can be a badge. Wide bands and continuous rims still blend.
            let nearEdge = min(CGFloat(left) - bounds.minX, bounds.maxX - CGFloat(right)) < bounds.width * 0.19
                || min(CGFloat(bottom) - bounds.minY, bounds.maxY - CGFloat(top)) < bounds.height * 0.19
            if nearEdge, component.count >= 8, CGFloat(right - left) <= bounds.width * 0.44,
               CGFloat(top - bottom) <= bounds.height * 0.44 {
                for index in component { accents[index] = .detail }
                found = true
            }
        }
        return found
    }

    private static func containsDetail(in accents: [AccentPixel], at index: Int, side: Int) -> Bool {
        if accents[index] == .detail { return true }
        // The lettering can match the plate color. Fill short gaps enclosed by the badge.
        let x = index % side, y = index / side
        func reachesDetail(dx: Int, dy: Int) -> Bool {
            for step in 1...3 {
                let nx = x + dx * step, ny = y + dy * step
                guard (0..<side).contains(nx), (0..<side).contains(ny) else { return false }
                if accents[ny * side + nx] == .detail { return true }
            }
            return false
        }
        return (reachesDetail(dx: -1, dy: 0) && reachesDetail(dx: 1, dy: 0))
            || (reachesDetail(dx: 0, dy: -1) && reachesDetail(dx: 0, dy: 1))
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
