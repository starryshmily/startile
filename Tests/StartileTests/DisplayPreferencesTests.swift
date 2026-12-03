import AppKit
import Carbon.HIToolbox
import Testing
@testable import Startile

@MainActor
struct DisplayPreferencesTests {
    @Test func olderLayoutsUseDefaultTileSizeAndNewScaleAffectsGeometry() throws {
        let data = Data(#"{"columns":3,"groupGap":24,"tileGap":8,"sidebarVisible":true,"sidebarWidth":236}"#.utf8)
        var options = try JSONDecoder().decode(BoardOptions.self, from: data)
        #expect(options.tileSize == 42)
        #expect(options.iconRatio == 40)
        #expect(options.iconScale == 0.9)
        #expect(options.appTileNamesVisible)
        #expect(!options.folderTileNamesVisible)
        options.tileSize = 62
        options.iconRatio = 100
        options.appTileNamesVisible = false
        #expect(!options.appTileNamesVisible)
        #expect(!options.folderTileNamesVisible)
        options.folderTileNamesVisible = true
        #expect(!options.appTileNamesVisible)
        #expect(options.folderTileNamesVisible)
        #expect(options.isValid)
        let group = TileGroup(name: "应用", tiles: [BoardTile(id: "test", size: .small)])
        let layout = GroupPlacement(group: group, tileGap: options.tileGap, tileSide: CGFloat(options.tileSize))
        let tile = try #require(layout.tiles.first)
        #expect(layout.frame(for: tile).width == 62)
        #expect(try JSONDecoder().decode(BoardOptions.self, from: JSONEncoder().encode(options)) == options)
    }

    @Test func directNumericEntryRejectsInvalidAndOutsideValues() {
        #expect(SettingNumber.validated("  175 ", in: 160...340) == 175)
        #expect(SettingNumber.validated("340", in: 160...340) == 340)
        #expect(SettingNumber.validated("159", in: 160...340) == nil)
        #expect(SettingNumber.validated("341", in: 160...340) == nil)
        #expect(SettingNumber.validated("180.5", in: 160...340) == nil)
        #expect(SettingNumber.validated("200px", in: 160...340) == nil)
    }

    @Test func legacyIconRatioRetainsItsSizeOnTheNewScale() throws {
        let data = Data(#"{"columns":3,"groupGap":24,"tileGap":8,"sidebarVisible":true,"sidebarWidth":236,"savedIconRatio":150}"#.utf8)
        var options = try JSONDecoder().decode(BoardOptions.self, from: data)
        #expect(options.iconRatio == 100)
        #expect(options.iconScale == 1.5)
        #expect(options.isValid)
        options.iconRatio = 0
        #expect(options.iconScale == 0.5)
        #expect(options.isValid)
        options.iconRatio = 101
        #expect(!options.isValid)
    }

    @Test func tileAppearanceDefaultsAndOverridesRoundTrip() throws {
        let data = Data(#"{"columns":3,"groupGap":24,"tileGap":8,"sidebarVisible":true,"sidebarWidth":236}"#.utf8)
        var options = try JSONDecoder().decode(BoardOptions.self, from: data)
        #expect(!options.appIconColorEnabled)
        #expect(options.customTileCornerRadius == nil)
        #expect(options.tileCornerRadius(shortSide: 42) == 9)
        #expect(options.tileCornerRadius(shortSide: 100) == 9)
        options.appIconColorEnabled = true
        options.tileCornerRadius = 30
        #expect(options.tileCornerRadius(shortSide: 42) == 21)
        #expect(options.tileCornerRadius(shortSide: 100) == 30)
        #expect(try JSONDecoder().decode(BoardOptions.self, from: JSONEncoder().encode(options)) == options)
        options.tileCornerRadius = 57
        #expect(!options.isValid)
        options.customTileCornerRadius = nil
        options.appIconColorEnabled = false
        #expect(options == BoardOptions())
    }

    @Test func appIconColorIgnoresTransparentPaddingAndChoosesReadableText() throws {
        let size = CGSize(width: 32, height: 32)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: 0.1, green: 0.2, blue: 0.7, alpha: 1).setFill()
            rect.insetBy(dx: 8, dy: 8).fill()
            return true
        }
        let color = try #require(AppIconColor.sample(image))
        #expect(abs(color.red - 0.1) < 0.03)
        #expect(abs(color.green - 0.2) < 0.03)
        #expect(abs(color.blue - 0.7) < 0.03)
        #expect(!color.prefersDarkText)
        #expect(AppIconColor(red: 1, green: 1, blue: 1).prefersDarkText)
        #expect(AppIconColor.sample(NSImage(size: size, flipped: false) { _ in true }) == nil)
    }

    @Test func tileArtworkRemovesRecognizableBackplateAndKeepsCentralMark() throws {
        let size = CGSize(width: 160, height: 160)
        let icon = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: 0.14, green: 0.82, blue: 0.34, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 10), xRadius: 28, yRadius: 28).fill()
            NSColor.white.setFill()
            CGRect(x: 58, y: 58, width: 44, height: 44).fill()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        let glyph = try #require(artwork.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(artwork.color.green > 0.8)
        #expect(!artwork.hasEdgeDetails)
        #expect(rep.colorAt(x: 35, y: 80)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 1)
        let unplated = NSImage(size: size, flipped: false) { _ in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: 50, y: 50, width: 60, height: 60)).fill()
            return true
        }
        #expect(TileIconArtwork.make(unplated)?.foreground == nil)
    }

    @Test func tileArtworkKeepsBadgeAndPlateColoredLetteringAtAllFourCorners() throws {
        let size = CGSize(width: 160, height: 160)
        let corners = [CGPoint(x: 12, y: 12), CGPoint(x: 126, y: 12),
                       CGPoint(x: 12, y: 126), CGPoint(x: 126, y: 126)]
        let icon = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.insetBy(dx: 8, dy: 8).fill()
            for point in corners {
                NSColor(srgbRed: 0, green: 0.3, blue: 0.9, alpha: 1).setFill()
                CGRect(origin: point, size: CGSize(width: 22, height: 22)).fill()
                NSColor.white.setFill()
                CGRect(x: point.x + 10, y: point.y + 5, width: 2, height: 12).fill()
            }
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        #expect(artwork.hasEdgeDetails)
        let glyph = try #require(artwork.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        for point in corners {
            #expect(rep.colorAt(x: Int(point.x) + 2, y: Int(point.y) + 8)?.alphaComponent == 1)
            #expect(rep.colorAt(x: Int(point.x) + 10, y: Int(point.y) + 8)?.alphaComponent == 1)
        }
        #expect(rep.colorAt(x: 40, y: 17)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 0)
    }

    @Test func circularGradientRemovesNeutralBackingAndRim() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 9, dy: 9), xRadius: 27, yRadius: 27).fill()
            let disk = NSBezierPath(ovalIn: rect.insetBy(dx: 20, dy: 20))
            NSGradient(starting: NSColor(srgbRed: 0.92, green: 0.45, blue: 0.73, alpha: 1),
                       ending: NSColor(srgbRed: 0.57, green: 0.46, blue: 0.94, alpha: 1))?.draw(in: disk, angle: 90)
            NSColor.white.setFill()
            CGRect(x: 56, y: 62, width: 48, height: 36).fill()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        let glyph = try #require(artwork.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(artwork.color.blue > 0.65)
        #expect(!artwork.hasEdgeDetails)
        #expect(rep.colorAt(x: 18, y: 80)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 32)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 1)
    }

    @Test func folderPreviewTrimsPaddingWithoutLosingAsymmetricEdgeArtwork() throws {
        let icon = NSImage(size: CGSize(width: 192, height: 192), flipped: false) { _ in
            NSColor.blue.setFill()
            CGRect(x: 25, y: 60, width: 130, height: 98).fill()
            NSColor.red.setFill()
            CGRect(x: 18, y: 150, width: 9, height: 9).fill()
            return true
        }
        let preview = AppIcon.croppedForFolderPreview(icon)
        #expect(preview.size == CGSize(width: 141, height: 103))
        let bitmap = try #require(preview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        let badge = try #require(rep.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB))
        #expect(badge.redComponent > 0.9)
        #expect(badge.alphaComponent == 1)
    }

    @Test func folderPreviewPreservesNativeCornersAndRecognizesRoundedSquare() throws {
        let size = CGSize(width: 192, height: 192)
        let square = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 16, dy: 16), xRadius: 32, yRadius: 32).fill()
            NSColor.red.setFill()
            CGRect(x: 89, y: 89, width: 14, height: 14).fill()
            return true
        }
        let circle = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 16, dy: 16)).fill()
            return true
        }
        let squared = AppIcon.croppedForFolderPreview(square)
        let squareRep = NSBitmapImageRep(cgImage: try #require(squared.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        #expect(squareRep.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(AppIcon.previewCornerRatio(squared) != nil)
        #expect((squareRep.colorAt(x: 80, y: 80)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.9)
        let circular = AppIcon.croppedForFolderPreview(circle)
        let circleRep = NSBitmapImageRep(cgImage: try #require(circular.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        #expect(circleRep.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(AppIcon.previewCornerRatio(circular) == nil)
    }

    @Test func keyboardRecorderUsesPhysicalKeyAndCarbonModifiers() throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.control, .shift], timestamp: 0, windowNumber: 0, context: nil,
            characters: "K", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
        let shortcut = try #require(ShortcutBinding(event: event))
        #expect(shortcut.keyCode == kVK_ANSI_K)
        #expect(shortcut.modifiers == controlKey | shiftKey)
        #expect(shortcut.display == "⌃⇧K")
        let unmodified = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
        #expect(ShortcutBinding(event: unmodified) == nil)
    }
}
