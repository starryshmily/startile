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
    static func croppedForFolderPreview(_ icon: NSImage, fillsTile: Bool = false) -> NSImage {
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
        let crop: CGRect
        if fillsTile, let backing = squareBackingBounds(bytes, side: side, visible: (left, top, right, bottom)) {
            // Match the tile to the solid native plate, excluding its shadow.
            crop = backing
        } else {
            let margin: CGFloat = fillsTile ? 1 : 2
            crop = bounds.insetBy(dx: -margin, dy: -margin).intersection(canvas)
        }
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
    var edgeToEdge: EdgeArtwork? = nil
    var edgeBadges: [EdgeBadge] = []

    struct EdgeBadge: Identifiable {
        enum Anchor: Hashable {
            case topLeft, topRight, bottomLeft, bottomRight
            case top(CGFloat), right(CGFloat), bottom(CGFloat), left(CGFloat)

            var isCorner: Bool {
                switch self {
                case .topLeft, .topRight, .bottomLeft, .bottomRight: true
                default: false
                }
            }
        }

        let anchor: Anchor
        let image: NSImage
        let proportion: CGFloat
        var id: Anchor { anchor }

        func frame(in tile: CGSize, radius: CGFloat) -> CGRect {
            let shortSide = min(tile.width, tile.height)
            let side = shortSide * proportion * (anchor.isCorner ? 1 : 0.78)
            let scale = side / max(image.size.width, image.size.height)
            let width = image.size.width * scale, height = image.size.height * scale
            func position(_ fraction: CGFloat, along length: CGFloat, badge extent: CGFloat) -> CGFloat {
                let inset = min(radius, (length - extent) / 2)
                return min(length - extent - inset, max(inset, length * fraction - extent / 2))
            }
            let origin: CGPoint = switch anchor {
            case .topLeft: .zero
            case .topRight: CGPoint(x: tile.width - width, y: 0)
            case .bottomLeft: CGPoint(x: 0, y: tile.height - height)
            case .bottomRight: CGPoint(x: tile.width - width, y: tile.height - height)
            case .top(let x): CGPoint(x: position(x, along: tile.width, badge: width), y: 0)
            case .bottom(let x): CGPoint(x: position(x, along: tile.width, badge: width), y: tile.height - height)
            case .left(let y): CGPoint(x: 0, y: position(y, along: tile.height, badge: height))
            case .right(let y): CGPoint(x: tile.width - width, y: position(y, along: tile.height, badge: height))
            }
            return CGRect(origin: origin, size: CGSize(width: width, height: height))
        }
    }

    struct EdgeArtwork {
        let image: NSImage
        let edgeColors: [AppIconColor]
        let prefersDarkCaption: Bool
        let solidExtension: AppIconColor?
    }

    private enum AccentPixel: UInt8 {
        case background, candidate, visited, detail, plateHighlight, plateRim, connectedForeground, cornerLabel
    }

    private struct EdgeDetail {
        let bounds: CGRect
        let pixels: [Int]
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
        removeCornerLabels(pixels: pixels, side: side, bounds: bounds)
        if let artwork = removingCircularBackplate(context: context, pixels: pixels, side: side, bounds: bounds) {
            return artwork
        }
        let hasSquareBacking = Self.hasSquareBacking(pixels, side: side, bounds: bounds)
        func originalArtwork(allowPlateRemoval: Bool = true) -> Self? {
            if allowPlateRemoval, hasSquareBacking,
               let unified = removingSmoothPlate(context: context, pixels: pixels, side: side, bounds: bounds) {
                return unified
            }
            guard let color = AppIconColor.sample(icon) else { return nil }
            let edges = hasSquareBacking ? extendingEdges(pixels: pixels, side: side, bounds: bounds) : nil
            return Self(color: color, foreground: nil, hasEdgeDetails: false, edgeToEdge: edges)
        }
        if hasSquareBacking, hasMulticolorEdges(pixels: pixels, side: side, bounds: bounds) {
            // A badge and a colored mark on another edge can register as
            // multiple hues even when most of the icon rests on a neutral plate.
            if let artwork = removingSmoothPlate(context: context, pixels: pixels, side: side, bounds: bounds,
                                                requireNeutralPlate: true) {
                return artwork
            }
            return originalArtwork(allowPlateRemoval: false)
        }

        // Sample all four sides so wide artwork cannot dominate the plate color.
        var edgeColors: [AppIconColor] = []
        for fx in [0.10, 0.15, 0.85, 0.90] {
            for step in 0...10 {
                let x = minX + Int(Double(width) * fx)
                let y = minY + Int(Double(height) * (0.28 + 0.046 * Double(step)))
                let i = offset(x, y)
                if pixels[i + 3] >= 230 { edgeColors.append(color(at: i)) }
            }
        }
        for fy in [0.08, 0.13, 0.87, 0.92] {
            for step in 0...10 {
                let x = minX + Int(Double(width) * (0.28 + 0.046 * Double(step)))
                let y = minY + Int(Double(height) * fy)
                let i = offset(x, y)
                if pixels[i + 3] >= 230 { edgeColors.append(color(at: i)) }
            }
        }
        let clusters = edgeColors.map { seed in edgeColors.filter { $0.distance(to: seed) <= 0.11 } }
        guard let cluster = clusters.max(by: { $0.count < $1.count }),
              cluster.count * 5 >= edgeColors.count * 3 else {
            return originalArtwork()
        }
        let count = Double(cluster.count)
        var plate = AppIconColor(red: cluster.reduce(0) { $0 + $1.red } / count,
                                 green: cluster.reduce(0) { $0 + $1.green } / count,
                                 blue: cluster.reduce(0) { $0 + $1.blue } / count)
        let spread = cluster.map { $0.distance(to: plate) }.sorted()
        let variation = spread[spread.count * 9 / 10]
        let saturation = max(plate.red, plate.green, plate.blue) - min(plate.red, plate.green, plate.blue)
        let neutral = saturation < 0.15
        let contourInset = max(2, Int(Double(width) * 0.04))
        func contourColor(at y: Int, inset: Int) -> AppIconColor? {
            let left = offset(minX + inset, y)
            let right = offset(maxX - inset, y)
            guard pixels[left + 3] >= 230, pixels[right + 3] >= 230 else { return nil }
            let a = color(at: left), b = color(at: right)
            guard a.distance(to: b) < 0.085 else { return nil }
            return AppIconColor(red: (a.red + b.red) / 2, green: (a.green + b.green) / 2, blue: (a.blue + b.blue) / 2)
        }
        var usesContour = false
        if let rim = contourColor(at: minY + height / 2, inset: contourInset),
           max(rim.red, rim.green, rim.blue) - min(rim.red, rim.green, rim.blue) < 0.12,
           rim.distance(to: plate) > 0.12 {
            let witnesses = [0.32, 0.40, 0.60, 0.68].compactMap {
                contourColor(at: minY + Int(Double(height) * $0), inset: contourInset)
            }.filter { $0.distance(to: rim) < 0.10 }
            if witnesses.count >= 3 {
                plate = rim
                usesContour = true
            }
        }
        let lower = usesContour ? 0.045 : min(0.13, max(neutral ? 0.033 : 0.043, variation + (neutral ? 0.013 : 0.025)))
        let upper = lower + (usesContour ? 0.07 : neutral ? 0.052 : 0.09)
        let backgrounds = (0..<side).map { y -> AppIconColor in
            guard usesContour, (minY...maxY).contains(y) else { return plate }
            let nearEnd = min(y - minY, maxY - y) < height / 6
            let insets = nearEnd ? [width / 4, width / 8, contourInset] : [contourInset, width / 8, width / 4]
            for inset in insets {
                if let candidate = contourColor(at: y, inset: inset), candidate.distance(to: plate) < 0.15 {
                    return candidate
                }
            }
            return plate
        }

        var accents = [AccentPixel](repeating: .background, count: side * side)
        for index in accents.indices where pixels[index * 4 + 3] >= 208 {
            if color(at: index * 4).distance(to: backgrounds[index / side]) >= upper + 0.045 {
                accents[index] = .candidate
            }
        }
        let edgeDetails = markEdgeDetails(in: &accents, side: side, bounds: bounds)
        let hasEdgeDetails = !edgeDetails.isEmpty
        if hasSquareBacking, accents.contains(.plateRim),
           let artwork = removingEnclosingRim(context: context, pixels: pixels, side: side, bounds: bounds,
                                               accents: accents, edgeDetails: edgeDetails) {
            return artwork
        }

        // Reject a matte that would erase a substantial portion of the original
        // high-contrast artwork or keep a rim-shaped band around the edges.
        if hasSquareBacking && !usesContour {
            var strongPixels = 0
            var weakenedPixels = 0
            var peripheralPixels = 0
            for y in minY...maxY {
                for x in minX...maxX {
                    let i = offset(x, y)
                    guard accents[i / 4] != .plateHighlight, accents[i / 4] != .plateRim, pixels[i + 3] >= 230,
                          color(at: i).distance(to: backgrounds[y]) >= upper + 0.025 else { continue }
                    strongPixels += 1
                    let inset = min(Double(min(x - minX, maxX - x)) / Double(width),
                                    Double(min(y - minY, maxY - y)) / Double(height))
                    if accents[i / 4] != .connectedForeground {
                        if inset < 0.12, !containsDetail(in: accents, at: i / 4, side: side) { weakenedPixels += 1 }
                        if inset < 0.20 { peripheralPixels += 1 }
                    }
                }
            }
            if strongPixels < 24 || weakenedPixels * 6 > strongPixels
                || (!hasEdgeDetails && peripheralPixels > width * height / 11) {
                return originalArtwork()
            }
        }
        for y in 0..<side {
            let background = backgrounds[y]
            for x in 0..<side {
                let i = offset(x, y)
                guard pixels[i + 3] > 0 else { continue }
                if accents[i / 4] == .plateHighlight || accents[i / 4] == .plateRim {
                    pixels.advanced(by: i).update(repeating: 0, count: 4)
                    continue
                }
                if accents[i / 4] == .connectedForeground { continue }
                let dx = Double(min(x - minX, maxX - x)) / Double(width)
                let dy = Double(min(y - minY, maxY - y)) / Double(height)
                let edgeWeight = usesContour
                    ? smooth((min(dx, dy) - 0.025) / 0.035)
                    : smooth((min(dx, dy) - 0.025) / 0.15)
                let colorWeight = smooth((color(at: i).distance(to: background) - lower) / (upper - lower))
                let protected = hasEdgeDetails && pixels[i + 3] >= 128
                    && containsDetail(in: accents, at: i / 4, side: side)
                let cornerWeight = usesContour ? smooth((0.58 - hypot(0.5 - dx, 0.5 - dy)) / 0.10) : 1
                let weight = protected && !usesContour ? 1 : (protected ? 1 : edgeWeight * colorWeight) * cornerWeight
                for channel in 0..<4 {
                    pixels[i + channel] = UInt8((Double(pixels[i + channel]) * weight).rounded())
                }
            }
        }
        if usesContour { removeDetachedRimPixels(pixels, side: side, bounds: bounds) }
        return plateArtwork(color: plate, context: context, pixels: pixels, side: side, bounds: bounds,
                            edgeDetails: usesContour ? [] : edgeDetails, hasEdgeDetails: hasEdgeDetails)
    }

    private static func removingEnclosingRim(context: CGContext, pixels: UnsafeMutablePointer<UInt8>,
                                             side: Int, bounds: CGRect, accents: [AccentPixel],
                                             edgeDetails: [EdgeDetail]) -> Self? {
        func sample(_ x: Int, _ y: Int) -> AppIconColor {
            let i = (y * side + x) * 4
            let alpha = Double(max(1, pixels[i + 3]))
            return AppIconColor(red: Double(pixels[i]) / alpha, green: Double(pixels[i + 1]) / alpha,
                                blue: Double(pixels[i + 2]) / alpha)
        }
        func mix(_ a: AppIconColor, _ b: AppIconColor, fraction t: Double) -> AppIconColor {
            AppIconColor(red: a.red + (b.red - a.red) * t, green: a.green + (b.green - a.green) * t,
                         blue: a.blue + (b.blue - a.blue) * t)
        }
        // Fit a two-axis gradient from inside the rim. Reject uneven corner
        // samples so this path cannot flatten a textured or multicolored icon.
        let samples: [AppIconColor?] = [0.22, 0.78].flatMap { fy in
            [0.18, 0.82].map { fx in
                let x = Int(bounds.minX + bounds.width * fx), y = Int(bounds.minY + bounds.height * fy)
                let colors = (-1...1).flatMap { dy in (-1...1).map { dx in sample(x + dx, y + dy) } }
                let middle = colors[4]
                guard colors.allSatisfy({ $0.distance(to: middle) < 0.07 }) else { return nil }
                return middle
            }
        }
        guard let topLeft = samples[0], let topRight = samples[1], let bottomLeft = samples[2], let bottomRight = samples[3],
              [topRight, bottomLeft, bottomRight].allSatisfy({ $0.distance(to: topLeft) < 0.32 }) else { return nil }
        let plate = mix(mix(topLeft, topRight, fraction: 0.5), mix(bottomLeft, bottomRight, fraction: 0.5), fraction: 0.5)
        let badges = edgeDetails.filter {
            min($0.bounds.width, $0.bounds.height) >= min(bounds.width, bounds.height) * 0.07
                && CGFloat($0.pixels.count) >= $0.bounds.width * $0.bounds.height * 0.25
        }
        var protectedAccents = [AccentPixel](repeating: .background, count: side * side)
        for badge in badges {
            for index in badge.pixels { protectedAccents[index] = .detail }
        }
        for y in 0..<side {
            let fy = (Double(y) - bounds.minY) / bounds.height
            let left = mix(topLeft, bottomLeft, fraction: (fy - 0.22) / 0.56)
            let right = mix(topRight, bottomRight, fraction: (fy - 0.22) / 0.56)
            for x in 0..<side {
                let index = y * side + x
                let fx = (Double(x) - bounds.minX) / bounds.width
                let edge = min(fx, 1 - fx, fy, 1 - fy)
                let color = sample(x, y)
                let background = mix(left, right, fraction: (fx - 0.18) / 0.64)
                let contrast = smooth((color.distance(to: background) - 0.075) / 0.12)
                let accent = accents[index]
                let protected = containsDetail(in: protectedAccents, at: index, side: side)
                let weight = accent == .plateRim ? 0 : protected ? 1 : contrast * smooth((edge - 0.070) / 0.09)
                for channel in 0..<4 {
                    let i = index * 4 + channel
                    pixels[i] = UInt8((Double(pixels[i]) * weight).rounded())
                }
            }
        }
        return plateArtwork(color: plate, context: context, pixels: pixels, side: side, bounds: bounds,
                            edgeDetails: badges, hasEdgeDetails: !badges.isEmpty)
    }

    private static func removingSmoothPlate(context: CGContext, pixels: UnsafeMutablePointer<UInt8>,
                                            side: Int, bounds: CGRect, requireNeutralPlate: Bool = false) -> Self? {
        func sample(_ x: Int, _ y: Int) -> AppIconColor? {
            let i = (y * side + x) * 4
            let alpha = Double(pixels[i + 3])
            guard alpha >= 225 else { return nil }
            return AppIconColor(red: Double(pixels[i]) / alpha, green: Double(pixels[i + 1]) / alpha,
                                blue: Double(pixels[i + 2]) / alpha)
        }
        func median(_ values: [AppIconColor]) -> AppIconColor {
            let mid = values.count / 2
            return AppIconColor(red: values.map(\.red).sorted()[mid],
                                green: values.map(\.green).sorted()[mid],
                                blue: values.map(\.blue).sorted()[mid])
        }
        func chroma(_ color: AppIconColor) -> AppIconColor {
            let peak = max(0.05, color.red, color.green, color.blue)
            return AppIconColor(red: color.red / peak, green: color.green / peak, blue: color.blue / peak)
        }
        let left = Int(bounds.minX), right = Int(bounds.maxX)
        let top = Int(bounds.minY), bottom = Int(bounds.maxY)
        let inset = max(3, Int(bounds.width * 0.055))
        let rows = (0...8).map { top + Int(bounds.height * (0.10 + Double($0) * 0.10)) }
        let rim = rows.map { y in
            [left + inset, left + inset * 2, right - inset * 2, right - inset].compactMap { sample($0, y) }
        }
        let colors = rim.flatMap { $0 }
        guard colors.count >= 24 else { return nil }
        let reference = median(colors)
        let inliers = colors.filter { $0.distance(to: reference) <= 0.21 }
        guard inliers.count * 4 >= colors.count * 3 else { return nil }
        if requireNeutralPlate {
            let neutral = colors.filter { color in
                max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue) < 0.08
                    && color.distance(to: reference) <= 0.10
            }
            guard neutral.count * 4 >= colors.count * 3 else { return nil }
        }
        let planes = rim.map { band in
            let matched = band.filter { $0.distance(to: reference) <= 0.21 }
            return matched.isEmpty ? reference : median(matched)
        }
        let backgrounds = (0..<side).map { y -> AppIconColor in
            let fraction = (CGFloat(y) - bounds.minY) / bounds.height
            let band = min(8, max(0, (fraction - 0.10) * 10))
            let first = Int(band), last = min(8, first + 1)
            let t = band - CGFloat(first)
            let a = planes[first], b = planes[last]
            return AppIconColor(red: a.red + (b.red - a.red) * t,
                                green: a.green + (b.green - a.green) * t,
                                blue: a.blue + (b.blue - a.blue) * t)
        }
        var rowBounds = Array(repeating: (low: side, high: -1), count: side)
        var columnBounds = rowBounds
        var accents = [AccentPixel](repeating: .background, count: side * side)
        for y in top...bottom {
            for x in left...right {
                guard let color = sample(x, y) else { continue }
                rowBounds[y].low = min(rowBounds[y].low, x)
                rowBounds[y].high = max(rowBounds[y].high, x)
                columnBounds[x].low = min(columnBounds[x].low, y)
                columnBounds[x].high = max(columnBounds[x].high, y)
                if color.distance(to: backgrounds[y]) > 0.24 {
                    accents[y * side + x] = .candidate
                }
            }
        }
        let edgeDetails = markEdgeDetails(in: &accents, side: side, bounds: bounds, minimumThickness: 3)
        let hasDetails = !edgeDetails.isEmpty
        var weights = [Double](repeating: 0, count: side * side)
        var visible = 0
        let shortSide = min(bounds.width, bounds.height)
        for y in top...bottom {
            let backgroundChroma = chroma(backgrounds[y])
            for x in left...right {
                let index = y * side + x
                guard accents[index] != .plateHighlight, accents[index] != .plateRim, let color = sample(x, y) else { continue }
                let edge = min(x - rowBounds[y].low, rowBounds[y].high - x,
                               y - columnBounds[x].low, columnBounds[x].high - y)
                let difference = color.distance(to: backgrounds[y])
                let keepDetail = hasDetails && containsDetail(in: accents, at: index, side: side)
                let sharesPlateHue = chroma(color).distance(to: backgroundChroma) < 0.15
                let rim = sharesPlateHue
                    ? smooth((Double(edge) - shortSide * 0.115) / (shortSide * 0.06))
                    : smooth(Double(edge - 2) / 5)
                let weight = keepDetail || accents[index] == .connectedForeground
                    ? 1 : smooth((difference - 0.052) / 0.10) * rim
                weights[index] = weight
                if weight >= 0.65 { visible += 1 }
            }
        }
        let area = Int(bounds.width * bounds.height)
        guard visible * 100 >= area * 3, visible * 100 <= area * 72 else { return nil }
        for (index, weight) in weights.enumerated() {
            for channel in 0..<4 {
                let i = index * 4 + channel
                pixels[i] = UInt8((Double(pixels[i]) * weight).rounded())
            }
        }
        return plateArtwork(color: reference, context: context, pixels: pixels, side: side, bounds: bounds,
                            edgeDetails: edgeDetails, hasEdgeDetails: hasDetails)
    }

    private static func plateArtwork(color: AppIconColor, context: CGContext, pixels: UnsafeMutablePointer<UInt8>,
                                     side: Int, bounds: CGRect, edgeDetails: [EdgeDetail], hasEdgeDetails: Bool) -> Self? {
        var badges: [EdgeBadge] = []
        for component in edgeDetails {
            let detail = component.bounds
            let span = min(bounds.width, bounds.height)
            let proportion = max(detail.width, detail.height) / span
            guard min(detail.width, detail.height) >= span * 0.10 else { continue }
            let tolerance = span * 0.023
            let left = detail.minX - bounds.minX <= tolerance
            let right = bounds.maxX + 1 - detail.maxX <= tolerance
            let top = detail.minY - bounds.minY <= tolerance
            let bottom = bounds.maxY + 1 - detail.maxY <= tolerance
            let anchor: EdgeBadge.Anchor
            if (left || right) && (top || bottom) {
                anchor = top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
            } else {
                guard proportion <= 0.39 else { continue }
                // Require a compact, filled component touching the source edge.
                // Thin rules, shadows and bevel highlights remain in the artwork.
                guard CGFloat(component.pixels.count) >= detail.width * detail.height * 0.56 else { continue }
                let horizontal = top || bottom
                let extent = horizontal ? detail.width : detail.height
                let edge = Int(horizontal ? (top ? detail.minY : detail.maxY - 1)
                    : (left ? detail.minX : detail.maxX - 1))
                let attachment = Set(component.pixels.compactMap { pixel -> Int? in
                    let coordinate = horizontal ? pixel / side : pixel % side
                    guard abs(coordinate - edge) <= 1 else { return nil }
                    return horizontal ? pixel % side : pixel / side
                })
                guard CGFloat(attachment.count) >= extent * 0.65 else { continue }
                let x = (detail.midX - bounds.minX) / bounds.width
                let y = (detail.midY - bounds.minY) / bounds.height
                if top { anchor = .top(x) }
                else if bottom { anchor = .bottom(x) }
                else if left { anchor = .left(y) }
                else if right { anchor = .right(y) }
                else { continue }
            }
            guard !badges.contains(where: { $0.anchor == anchor }) else { continue }
            let crop = CGRect(x: detail.minX - (left ? 0 : 2), y: detail.minY - (top ? 0 : 2),
                              width: detail.width + (left ? 0 : 2) + (right ? 0 : 2),
                              height: detail.height + (top ? 0 : 2) + (bottom ? 0 : 2))
                .intersection(CGRect(x: 0, y: 0, width: side, height: side))
            let width = Int(crop.width), height = Int(crop.height)
            guard let space = context.colorSpace,
                  let badge = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: width * 4, space: space,
                                        bitmapInfo: context.bitmapInfo.rawValue),
                  let data = badge.data else { continue }
            let badgePixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
            var rows = [(left: Int, right: Int)](repeating: (side, -1), count: height)
            for index in component.pixels {
                let row = index / side - Int(crop.minY), column = index % side
                rows[row].left = min(rows[row].left, column)
                rows[row].right = max(rows[row].right, column)
            }
            // Copy the interior of the ribbon too, including lettering and
            // isolated colored pixels enclosed by its letters.
            for (localRow, range) in rows.enumerated() where range.left <= range.right {
                let row = localRow + Int(crop.minY)
                let start = max(Int(crop.minX), range.left - 2), end = min(Int(crop.maxX) - 1, range.right + 2)
                for column in start...end {
                    let index = row * side + column
                    // Include the antialiased edge while leaving nearby opaque artwork in place.
                    guard (range.left...range.right).contains(column) || pixels[index * 4 + 3] < 165 else { continue }
                    let target = (localRow * width + column - Int(crop.minX)) * 4
                    badgePixels.advanced(by: target).update(from: pixels.advanced(by: index * 4), count: 4)
                    pixels.advanced(by: index * 4).update(repeating: 0, count: 4)
                }
                // Extend only the outside of a corner ribbon. The tile's own
                // shape clips this fill, while the inward edge and text stay intact.
                if anchor.isCorner {
                    let edge = (left ? range.left : range.right) - Int(crop.minX)
                    let rowStart = localRow * width * 4
                    let source = badgePixels.advanced(by: rowStart + edge * 4)
                    let extensionRange = left ? 0..<edge : (edge + 1)..<width
                    for column in extensionRange {
                        badgePixels.advanced(by: rowStart + column * 4).update(from: source, count: 4)
                    }
                }
            }
            guard let image = badge.makeImage() else { return nil }
            badges.append(EdgeBadge(anchor: anchor, image: NSImage(cgImage: image, size: crop.size), proportion: proportion))
        }
        guard let image = context.makeImage() else { return nil }
        return Self(color: color, foreground: NSImage(cgImage: image, size: NSSize(width: side, height: side)),
                    hasEdgeDetails: hasEdgeDetails, edgeBadges: badges)
    }

    private static func hasSquareBacking(_ pixels: UnsafeMutablePointer<UInt8>, side: Int, bounds: CGRect) -> Bool {
        guard abs(bounds.width - bounds.height) <= 0.10 * bounds.width else { return false }
        let width = Int(bounds.width) + 1
        let height = Int(bounds.height) + 1
        let left = Int(bounds.minX), top = Int(bounds.minY)
        func solidPixels(at y: Int) -> Int {
            (left..<(left + width)).count { pixels[(y * side + $0) * 4 + 3] >= 230 }
        }
        guard [top + height / 10, top + height * 9 / 10].allSatisfy({ solidPixels(at: $0) * 100 >= width * 70 })
        else { return false }
        let solid = (top..<(top + height)).reduce(0) { $0 + solidPixels(at: $1) }
        return solid * 100 >= width * height * 85
    }

    private static func hasMulticolorEdges(pixels: UnsafeMutablePointer<UInt8>, side: Int, bounds: CGRect) -> Bool {
        func index(_ x: Int, _ y: Int) -> Int { (y * side + x) * 4 }
        var hues = [Int](repeating: 0, count: 6)
        for step in 2...10 {
            let fraction = Double(step) / 12
            let x = Int(bounds.minX + fraction * bounds.width)
            let y = Int(bounds.minY + fraction * bounds.height)
            for sample in [index(x, Int(bounds.minY) + 3), index(x, Int(bounds.maxY) - 3),
                           index(Int(bounds.minX) + 3, y), index(Int(bounds.maxX) - 3, y)] {
                guard pixels[sample + 3] >= 245 else { continue }
                let r = Int(pixels[sample]), g = Int(pixels[sample + 1]), b = Int(pixels[sample + 2])
                let high = max(r, g, b), spread = high - min(r, g, b)
                guard spread >= 65 else { continue }
                let hue = high == r ? Double(g - b) / Double(spread)
                    : high == g ? 2 + Double(b - r) / Double(spread)
                    : 4 + Double(r - g) / Double(spread)
                hues[(Int(hue.rounded()) + 6) % 6] += 1
            }
        }
        return hues.filter { $0 >= 2 }.count >= 3
    }

    private static func extendingEdges(pixels: UnsafeMutablePointer<UInt8>, side: Int, bounds: CGRect) -> EdgeArtwork? {
        func index(_ x: Int, _ y: Int) -> Int { (y * side + x) * 4 }
        let midX = Int(bounds.midX), midY = Int(bounds.midY)
        func opaqueSample(x: Int, y: Int) -> Int {
            var x = x, y = y
            while pixels[index(x, y) + 3] < 245, x != midX || y != midY {
                if x != midX { x += x < midX ? 1 : -1 }
                if y != midY { y += y < midY ? 1 : -1 }
            }
            return index(x, y)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let output = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                                        | CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = output.data else { return nil }
        let result = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let originalX = Int((bounds.minX + Double(x) * bounds.width / Double(side - 1)).rounded())
                let originalY = Int((bounds.minY + Double(y) * bounds.height / Double(side - 1)).rounded())
                let source = opaqueSample(x: originalX, y: originalY)
                let destination = index(x, y)
                let alpha = max(1, Int(pixels[source + 3]))
                for channel in 0..<3 {
                    result[destination + channel] = UInt8(min(255, Int(pixels[source + channel]) * 255 / alpha))
                }
                result[destination + 3] = 255
            }
        }
        // The bitmap starts at the top. Sample the lower center where the title is drawn.
        func sampledColor(columns: [Int], rows: [Int]) -> AppIconColor {
            var red = 0, green = 0, blue = 0
            for y in rows {
                for x in columns {
                    let i = index(x, y)
                    red += Int(result[i])
                    green += Int(result[i + 1])
                    blue += Int(result[i + 2])
                }
            }
            let samples = Double(255 * rows.count * columns.count)
            return AppIconColor(red: Double(red) / samples, green: Double(green) / samples, blue: Double(blue) / samples)
        }
        let center = (2...8).map { side * $0 / 10 }
        let captionBackground = sampledColor(columns: center, rows: [side * 4 / 5, side * 7 / 8, side * 19 / 20])
        let edgeColors = [sampledColor(columns: center, rows: [0]), sampledColor(columns: center, rows: [side - 1]),
                          sampledColor(columns: [0], rows: center), sampledColor(columns: [side - 1], rows: center)]
        // A mostly neutral perimeter can contain a colored badge or a short
        // decorative rule. Only the plate color should continue outside the icon.
        let samples = (1...9).flatMap { n -> [AppIconColor] in
            let position = n * side / 10
            return [sampledColor(columns: [position], rows: [0]),
                    sampledColor(columns: [position], rows: [side - 1]),
                    sampledColor(columns: [0], rows: [position]),
                    sampledColor(columns: [side - 1], rows: [position])]
        }
        let neutral = samples.filter {
            max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) < 0.075
        }
        let neutralExtension = neutral.first { reference in
            neutral.count(where: { $0.distance(to: reference) < 0.075 }) * 4 >= samples.count * 3
        }
        // Look just inside a thin decorative rim for a common plate color.
        let innerInset = side / 8
        let innerSides = [
            center.map { sampledColor(columns: [$0], rows: [innerInset]) },
            center.map { sampledColor(columns: [$0], rows: [side - 1 - innerInset]) },
            center.map { sampledColor(columns: [innerInset], rows: [$0]) },
            center.map { sampledColor(columns: [side - 1 - innerInset], rows: [$0]) },
        ]
        let innerSamples = innerSides.flatMap { $0 }
        let inliers = innerSamples.map { reference in
            innerSides.map { $0.filter { $0.distance(to: reference) <= 0.085 } }
        }.filter { $0.allSatisfy { $0.count >= 5 } }
            .map { $0.flatMap { $0 } }.max { $0.count < $1.count }
        var solidExtension = neutralExtension
        if solidExtension == nil, let inliers, inliers.count * 4 >= innerSamples.count * 3 {
            let count = Double(inliers.count)
            let plate = AppIconColor(red: inliers.reduce(0) { $0 + $1.red } / count,
                                     green: inliers.reduce(0) { $0 + $1.green } / count,
                                     blue: inliers.reduce(0) { $0 + $1.blue } / count)
            let rimExists = samples.count { $0.distance(to: plate) > 0.10 } >= samples.count / 3
            if rimExists {
                // Protect compact edge artwork while blending a continuous thin rim into the plate.
                var accents = [AccentPixel](repeating: .background, count: side * side)
                for y in 0..<side {
                    for x in 0..<side where sampledColor(columns: [x], rows: [y]).distance(to: plate) > 0.15 {
                        accents[y * side + x] = .candidate
                    }
                }
                _ = markEdgeDetails(in: &accents, side: side,
                                    bounds: CGRect(x: 0, y: 0, width: side - 1, height: side - 1),
                                    minimumThickness: 3)
                let base = [plate.red * 255, plate.green * 255, plate.blue * 255]
                for y in 0..<side {
                    for x in 0..<side {
                        let edge = Double(min(x, side - 1 - x, y, side - 1 - y)) / Double(side)
                        guard edge < 0.20 else { continue }
                        let accent = accents[y * side + x]
                        let keep = accent == .detail || accent == .connectedForeground ? 1 : smooth((edge - 0.10) / 0.10)
                        let start = index(x, y)
                        for channel in 0..<3 {
                            result[start + channel] = UInt8((base[channel] * (1 - keep) + Double(result[start + channel]) * keep).rounded())
                        }
                    }
                }
                solidExtension = plate
            }
        }
        guard let image = output.makeImage() else { return nil }
        return EdgeArtwork(image: NSImage(cgImage: image, size: NSSize(width: side, height: side)),
                           edgeColors: edgeColors,
                           prefersDarkCaption: solidExtension?.prefersDarkText ?? captionBackground.prefersDarkText,
                           solidExtension: solidExtension)
    }

    private static func removeDetachedRimPixels(_ pixels: UnsafeMutablePointer<UInt8>, side: Int, bounds: CGRect) {
        // Keep the solid artwork connected to the center and discard bright
        // fragments from the original plate near its perimeter.
        let core = bounds.insetBy(dx: bounds.width * 0.22, dy: bounds.height * 0.22)
        var retained = [Bool](repeating: false, count: side * side)
        var queue: [Int] = []
        for y in Int(core.minY)...Int(core.maxY) {
            for x in Int(core.minX)...Int(core.maxX) {
                let index = y * side + x
                guard pixels[index * 4 + 3] >= 35 else { continue }
                retained[index] = true
                queue.append(index)
            }
        }
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            let x = index % side, y = index / side
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                guard (0..<side).contains(nx), (0..<side).contains(ny) else { continue }
                let neighbor = ny * side + nx
                guard !retained[neighbor], pixels[neighbor * 4 + 3] >= 35 else { continue }
                retained[neighbor] = true
                queue.append(neighbor)
            }
        }
        guard !queue.isEmpty else { return }
        for index in retained.indices where !retained[index] && pixels[index * 4 + 3] != 0 {
            let x = index % side, y = index / side
            let adjacent = (x > 0 && retained[index - 1]) || (x + 1 < side && retained[index + 1])
                || (y > 0 && retained[index - side]) || (y + 1 < side && retained[index + side])
            if !adjacent { for channel in 0..<4 { pixels[index * 4 + channel] = 0 } }
        }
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
        guard let left = sample(Int((center.x - innerRadius).rounded()), Int(center.y)),
              let right = sample(Int((center.x + innerRadius).rounded()), Int(center.y)),
              left.distance(to: right) < 0.13 else { return nil }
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
              Double(kept) < diameter * diameter * 0.38 else { return nil }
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

    private static func removeCornerLabels(pixels: UnsafeMutablePointer<UInt8>, side: Int, bounds: CGRect) {
        func color(at index: Int) -> AppIconColor {
            let offset = index * 4
            let alpha = Double(max(1, pixels[offset + 3]))
            return AppIconColor(red: Double(pixels[offset]) / alpha,
                                green: Double(pixels[offset + 1]) / alpha,
                                blue: Double(pixels[offset + 2]) / alpha)
        }
        let samples = [0.08, 0.14, 0.86, 0.92].flatMap { edge in
            (0...10).flatMap { step -> [AppIconColor] in
                let along = 0.25 + Double(step) * 0.05
                return [(edge, along), (along, edge)].compactMap { x, y in
                    let index = Int(bounds.minY + bounds.height * y) * side + Int(bounds.minX + bounds.width * x)
                    return pixels[index * 4 + 3] >= 230 ? color(at: index) : nil
                }
            }
        }
        guard let cluster = samples.map({ seed in samples.filter { $0.distance(to: seed) < 0.08 } })
            .max(by: { $0.count < $1.count }), cluster.count * 5 >= samples.count * 3 else { return }
        let count = Double(cluster.count)
        let plate = AppIconColor(red: cluster.reduce(0) { $0 + $1.red } / count,
                                 green: cluster.reduce(0) { $0 + $1.green } / count,
                                 blue: cluster.reduce(0) { $0 + $1.blue } / count)
        var accents = [AccentPixel](repeating: .background, count: side * side)
        for index in accents.indices where pixels[index * 4 + 3] >= 128 {
            if color(at: index).distance(to: plate) > 0.22 { accents[index] = .candidate }
        }
        let labels = markEdgeDetails(in: &accents, side: side, bounds: bounds, removingCornerLabels: true)
        // Fill the complete horizontal span so plate-colored lettering inside
        // a promotional ribbon disappears with its surrounding color block.
        for label in labels {
            for y in Int(label.bounds.minY)..<Int(label.bounds.maxY) {
                let columns = label.pixels.filter { $0 / side == y }.map { $0 % side }
                guard let first = columns.min(), let last = columns.max() else { continue }
                for x in max(0, first - 1)...min(side - 1, last + 1) {
                    let offset = (y * side + x) * 4
                    let alpha = Double(pixels[offset + 3])
                    pixels[offset] = UInt8((plate.red * alpha).rounded())
                    pixels[offset + 1] = UInt8((plate.green * alpha).rounded())
                    pixels[offset + 2] = UInt8((plate.blue * alpha).rounded())
                }
            }
        }
    }

    private static func markEdgeDetails(in accents: inout [AccentPixel], side: Int, bounds: CGRect,
                                        minimumThickness: Int = 0, removingCornerLabels: Bool = false) -> [EdgeDetail] {
        var details: [EdgeDetail] = []
        var component: [Int] = []
        let interior = bounds.insetBy(dx: bounds.width * 0.22, dy: bounds.height * 0.22)
        for start in accents.indices where accents[start] == .candidate {
            component.removeAll(keepingCapacity: true)
            component.append(start)
            accents[start] = .visited
            var cursor = 0
            var left = start % side, right = left
            var bottom = start / side, top = bottom
            var interiorCount = 0
            while cursor < component.count {
                let index = component[cursor]
                cursor += 1
                let x = index % side, y = index / side
                if interior.contains(CGPoint(x: x, y: y)) { interiorCount += 1 }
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
            let componentWidth = right - left + 1, componentHeight = top - bottom + 1
            let shortSide = min(bounds.width, bounds.height)
            let rimDistance = max(1, shortSide * 0.02)
            let nearHorizontalRim = min(CGFloat(bottom) - bounds.minY, bounds.maxY - CGFloat(top)) <= rimDistance
            let nearVerticalRim = min(CGFloat(left) - bounds.minX, bounds.maxX - CGFloat(right)) <= rimDistance
            if removingCornerLabels,
               min(CGFloat(left) - bounds.minX, bounds.maxX - CGFloat(right)) <= shortSide * 0.12,
               min(CGFloat(bottom) - bounds.minY, bounds.maxY - CGFloat(top)) <= shortSide * 0.12,
               CGFloat(componentWidth) <= bounds.width * 0.68,
               CGFloat(componentHeight) <= bounds.height * 0.68,
               min(componentWidth, componentHeight) >= Int(shortSide * 0.10),
               component.count * 5 >= componentWidth * componentHeight,
               component.count * 100 < componentWidth * componentHeight * 86
                    || max(componentWidth, componentHeight) * 100 >= min(componentWidth, componentHeight) * 135,
               interiorCount * 20 < component.count {
                for index in component { accents[index] = .cornerLabel }
                details.append(EdgeDetail(bounds: CGRect(x: left, y: bottom, width: componentWidth, height: componentHeight),
                                          pixels: component))
                continue
            }
            if removingCornerLabels { continue }
            // An isolated, straight sliver against the outer plate is a bevel highlight.
            // Keeping it as an accent would leave a visible line after the plate is removed.
            // A thin enclosing component belongs to the source plate. A logo
            // that reaches just one edge, or runs through the center, stays intact.
            if CGFloat(componentWidth) >= bounds.width * 0.8,
               CGFloat(componentHeight) >= bounds.height * 0.8,
               component.count * 5 < componentWidth * componentHeight,
               interiorCount * 20 < component.count {
                for index in component { accents[index] = .plateRim }
                continue
            }
            let thickness = max(1, Int(shortSide * 0.02))
            if (nearHorizontalRim && componentHeight <= thickness && componentWidth >= max(6, componentHeight * 5))
                || (nearVerticalRim && componentWidth <= thickness && componentHeight >= max(6, componentWidth * 5)) {
                for index in component { accents[index] = .plateHighlight }
                continue
            }
            // Compact accents can contain lettering or a corner badge.
            let nearEdge = min(CGFloat(left) - bounds.minX, bounds.maxX - CGFloat(right)) < bounds.width * 0.19
                || min(CGFloat(bottom) - bounds.minY, bounds.maxY - CGFloat(top)) < bounds.height * 0.19
            // Artwork connected to the interior can legitimately meet the
            // plate edge. Keep those strokes without moving them as badges.
            if nearEdge, CGFloat(max(componentWidth, componentHeight)) > shortSide * 0.44, interiorCount >= 12 {
                for index in component { accents[index] = .connectedForeground }
                continue
            }
            let cornerReach = shortSide * 0.12
            let nearHorizontalCorner = min(CGFloat(bottom) - bounds.minY, bounds.maxY - CGFloat(top)) <= cornerReach
            let nearVerticalCorner = min(CGFloat(left) - bounds.minX, bounds.maxX - CGFloat(right)) <= cornerReach
            let fillRatio = CGFloat(component.count) / CGFloat(componentWidth * componentHeight)
            let cornerShape = CGFloat(max(componentWidth, componentHeight))
                >= CGFloat(min(componentWidth, componentHeight)) * 1.35 || fillRatio < 0.86
            let cornerAccent = nearHorizontalCorner && nearVerticalCorner && cornerShape
                && CGFloat(componentWidth) <= bounds.width * 0.58
                && CGFloat(componentHeight) <= bounds.height * 0.58
                && CGFloat(component.count) >= CGFloat(componentWidth * componentHeight) * 0.22
            let compactEdgeAccent = nearEdge && CGFloat(componentWidth) <= bounds.width * 0.44
                && CGFloat(componentHeight) <= bounds.height * 0.44
            if (cornerAccent || compactEdgeAccent), component.count >= 8,
               min(componentWidth, componentHeight) >= minimumThickness {
                for index in component { accents[index] = .detail }
                details.append(EdgeDetail(bounds: CGRect(x: left, y: bottom, width: right - left + 1, height: top - bottom + 1),
                                          pixels: component))
            }
        }
        return details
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
