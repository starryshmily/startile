import AppKit
import Carbon.HIToolbox
import Testing
@testable import Startile

@MainActor
struct DisplayPreferencesTests {
    @Test func stripNamesAreOptInAcrossBothOrientations() throws {
        var options = try JSONDecoder().decode(BoardOptions.self, from: JSONEncoder().encode(BoardOptions()))
        let strips = (2...4).flatMap { length in
            [TileSpan(columns: length, rows: 1), TileSpan(columns: 1, rows: length)]
        }
        #expect(!options.stripTileNamesVisible)
        #expect(strips.allSatisfy { !options.showsAppTileName(for: $0) })
        #expect(options.showsAppTileName(for: TileSpan(columns: 2, rows: 2)))
        options.stripTileNamesVisible = true
        options = try JSONDecoder().decode(BoardOptions.self, from: JSONEncoder().encode(options))
        #expect(strips.allSatisfy { options.showsAppTileName(for: $0) })
        #expect(!options.showsAppTileName(for: TileSpan(columns: 1, rows: 1)))
        options.appTileNamesVisible = false
        #expect(strips.allSatisfy { !options.showsAppTileName(for: $0) })
        options.appTileNamesVisible = true
        options.stripTileNamesVisible = false
        #expect(strips.allSatisfy { !options.showsAppTileName(for: $0) })
    }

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

    @Test func iconProportionOnlyScalesContentsOfMultiCellTiles() {
        let baseline = BoardOptions()
        var options = baseline
        let single = TileSpan(columns: 1, rows: 1)
        let wide = TileSpan(columns: 2, rows: 1)
        for value in [0, 40, 100] {
            options.iconRatio = value
            #expect(options.tileIconProportion(for: single) == 1)
            #expect(options.tileIconProportion(for: wide) == options.contentIconProportion)
            #expect(options.hasSameLayoutGeometry(as: baseline))
        }
        options.tileSize = 62
        #expect(!options.hasSameLayoutGeometry(as: baseline))
        #expect(options.tileIconProportion(for: single) == 1)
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
        #expect(options.tileCornerRadius(shortSide: 42) == 14)
        #expect(options.tileCornerRadius(shortSide: 100) == 14)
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

    @Test func folderAppNamesKeepTheOldPreferenceAndCanBeChangedIndependently() throws {
        let data = Data(#"{"columns":3,"groupGap":24,"tileGap":8,"sidebarVisible":true,"sidebarWidth":236,"hidesAppTileNames":true}"#.utf8)
        var options = try JSONDecoder().decode(BoardOptions.self, from: data)
        #expect(!options.folderAppNamesVisible)
        options.appTileNamesVisible = true
        #expect(!options.folderAppNamesVisible)
        options.folderAppNamesVisible = true
        options.appTileNamesVisible = false
        #expect(options.folderAppNamesVisible)
        let restored = try JSONDecoder().decode(BoardOptions.self, from: JSONEncoder().encode(options))
        #expect(restored.folderAppNamesVisible)
        #expect(!restored.appTileNamesVisible)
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

    @Test func tileArtworkRetainsABroadMarkThatMeetsBothSidesOfItsPlate() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor(white: 0.14, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 19, yRadius: 19).fill()
            NSColor.white.setStroke()
            let mark = NSBezierPath()
            mark.move(to: CGPoint(x: 8, y: 60))
            for point in [CGPoint(x: 35, y: 60), CGPoint(x: 80, y: 102),
                          CGPoint(x: 125, y: 60), CGPoint(x: 152, y: 60)] {
                mark.line(to: point)
            }
            mark.lineWidth = 8
            mark.stroke()
            return true
        }
        let glyph = try #require(TileIconArtwork.make(icon)?.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect((rep.colorAt(x: 10, y: 99)?.alphaComponent ?? 0) > 0.95)
        #expect((rep.colorAt(x: 149, y: 99)?.alphaComponent ?? 0) > 0.95)
        #expect(rep.colorAt(x: 22, y: 78)?.alphaComponent == 0)
    }

    @Test func tileArtworkRemovesAThinPlateHighlightWithoutErasingTheMark() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor(srgbRed: 0.12, green: 0.24, blue: 0.91, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 19, yRadius: 19).fill()
            NSColor.white.setFill()
            CGRect(x: 54, y: 151, width: 42, height: 1).fill()
            CGRect(x: 56, y: 62, width: 48, height: 36).fill()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        let glyph = try #require(artwork.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(rep.colorAt(x: 74, y: 8)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 1)
    }

    @Test func gradientPlateDropsAnEnclosingRimAndKeepsTheCenter() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 12, dy: 12), xRadius: 27, yRadius: 27).fill()
            let plate = NSBezierPath(roundedRect: rect.insetBy(dx: 17, dy: 17), xRadius: 22, yRadius: 22)
            NSGradient(starting: NSColor(srgbRed: 0.47, green: 0.65, blue: 0.85, alpha: 1),
                       ending: NSColor(srgbRed: 0.24, green: 0.39, blue: 0.69, alpha: 1))?.draw(in: plate, angle: -45)
            NSColor.white.setFill()
            CGRect(x: 60, y: 56, width: 40, height: 48).fill()
            return true
        }
        let foreground = try #require(TileIconArtwork.make(icon)?.foreground)
        let rep = NSBitmapImageRep(cgImage: try #require(foreground.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        #expect(rep.colorAt(x: 80, y: 13)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 13, y: 80)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 1)
    }

    @Test func neutralPlateRemovesCornerLabelAndKeepsCentralArtwork() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            let plate = NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 20, yRadius: 20)
            NSGraphicsContext.saveGraphicsState()
            plate.addClip()
            NSColor(white: 0.96, alpha: 1).setFill()
            rect.fill()
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: CGRect(x: -7, y: -7, width: 58, height: 58)).fill()
            NSColor(white: 0.96, alpha: 1).setFill()
            CGRect(x: 19, y: 19, width: 3, height: 14).fill()
            NSColor.systemRed.setFill()
            CGRect(x: 56, y: 143, width: 28, height: 9).fill()
            NSColor.systemGreen.setFill()
            CGRect(x: 84, y: 143, width: 28, height: 9).fill()
            NSColor.systemPurple.setFill()
            NSBezierPath(ovalIn: CGRect(x: 57, y: 57, width: 46, height: 46)).fill()
            CGRect(x: 43, y: 43, width: 4, height: 4).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        let glyph = try #require(artwork.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(artwork.edgeToEdge == nil)
        #expect(artwork.edgeBadges.isEmpty)
        #expect(rep.colorAt(x: 15, y: 133)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 20, y: 133)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 44, y: 115)?.alphaComponent == 1)
        #expect(rep.colorAt(x: 122, y: 132)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 80, y: 80)?.alphaComponent == 1)
    }

    @Test func broadRoundedCornerRibbonIsRemovedWithoutErasingMainMark() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            let plate = NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 26, yRadius: 26)
            NSGraphicsContext.saveGraphicsState()
            plate.addClip()
            NSColor(srgbRed: 0.20, green: 0.48, blue: 0.91, alpha: 1).setFill()
            rect.fill()
            let ribbon = NSBezierPath()
            ribbon.move(to: CGPoint(x: 8, y: 43))
            ribbon.line(to: CGPoint(x: 77, y: 8))
            ribbon.line(to: CGPoint(x: 8, y: 8))
            ribbon.close()
            NSColor.systemOrange.setFill()
            ribbon.fill()
            NSColor.white.setFill()
            NSAttributedString(string: "PRO", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .bold),
                                                            .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: 14, y: 16))
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: 64, y: 71, width: 35, height: 35)).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        #expect(artwork.edgeBadges.isEmpty)
        let foreground = try #require(artwork.foreground)
        let bitmap = try #require(foreground.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(rep.colorAt(x: 8, y: 8)?.alphaComponent == 0)
    }

    @Test func insetCornerBadgeIsRemovedWithoutErasingMainMark() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            let plate = NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 24, yRadius: 24)
            NSGraphicsContext.saveGraphicsState()
            plate.addClip()
            NSColor(srgbRed: 0.18, green: 0.44, blue: 0.88, alpha: 1).setFill()
            rect.fill()
            let badge = NSBezierPath()
            badge.move(to: CGPoint(x: 18, y: 18))
            badge.line(to: CGPoint(x: 18, y: 54))
            badge.line(to: CGPoint(x: 72, y: 18))
            badge.close()
            NSColor.systemYellow.setFill()
            badge.fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: 69, y: 74, width: 34, height: 34)).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }

        let artwork = try #require(TileIconArtwork.make(icon))
        #expect(artwork.edgeBadges.isEmpty)
        let foreground = try #require(artwork.foreground)
        let bitmap = try #require(foreground.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(rep.colorAt(x: 25, y: 135)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 85, y: 70)?.alphaComponent == 1)
    }

    @Test func neutralIconKeepsDarkArtworkNearTheSides() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor(srgbRed: 0.82, green: 0.82, blue: 0.82, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 16, dy: 16), xRadius: 23, yRadius: 23).fill()
            NSColor.darkGray.setFill()
            CGRect(x: 29, y: 50, width: 28, height: 60).fill()
            CGRect(x: 103, y: 50, width: 28, height: 60).fill()
            CGRect(x: 29, y: 67, width: 102, height: 26).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: 60, y: 60, width: 40, height: 40)).fill()
            return true
        }
        let glyph = try #require(TileIconArtwork.make(icon)?.foreground)
        let bitmap = try #require(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect((rep.colorAt(x: 32, y: 80)?.alphaComponent ?? 0) > 0.95)
        #expect(rep.colorAt(x: 22, y: 80)?.alphaComponent == 0)
    }

    @Test func compactEdgeTabStaysOnItsEdgeAcrossTileSizes() throws {
        let icon = NSImage(size: CGSize(width: 160, height: 160), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 19, yRadius: 19).fill()
            NSColor.black.setFill()
            CGRect(x: 90, y: 126, width: 27, height: 26).fill()
            CGRect(x: 50, y: 8, width: 44, height: 4).fill()
            NSColor.white.setFill()
            CGRect(x: 58, y: 60, width: 44, height: 44).fill()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon))
        let badge = try #require(artwork.edgeBadges.first)
        #expect(artwork.edgeBadges.count == 1)
        guard case .top(let fraction) = badge.anchor else {
            Issue.record("Expected the compact tab to attach to the top edge")
            return
        }
        #expect(fraction > 0.6 && fraction < 0.72)
        for size in [CGSize(width: 42, height: 42), CGSize(width: 42, height: 190), CGSize(width: 190, height: 42)] {
            let frame = badge.frame(in: size, radius: 14)
            #expect(frame.minY == 0)
            #expect(frame.minX >= 14)
            #expect(frame.maxX <= size.width - 14)
        }
    }

    @Test func shadedSquareUsesFullArtworkWhenItsPlateCannotBeSeparatedReliably() throws {
        let size = CGSize(width: 160, height: 160)
        let icon = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 10), xRadius: 25, yRadius: 25).addClip()
            NSColor(srgbRed: 0.42, green: 0.02, blue: 0.16, alpha: 1).setFill()
            rect.fill()
            NSColor(srgbRed: 0.68, green: 0.07, blue: 0.30, alpha: 1).setFill()
            CGRect(x: 0, y: 70, width: 160, height: 24).fill()
            NSColor(srgbRed: 0.95, green: 0.18, blue: 0.46, alpha: 1).setFill()
            CGRect(x: 0, y: 94, width: 160, height: 66).fill()
            NSColor.white.setFill()
            CGRect(x: 51, y: 64, width: 58, height: 35).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        let artwork = try #require(TileIconArtwork.make(icon)?.edgeToEdge)
        let bitmap = try #require(artwork.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: bitmap)
        #expect(rep.colorAt(x: 0, y: 0)?.alphaComponent == 1)
        #expect((rep.colorAt(x: 80, y: 80)?.usingColorSpace(.sRGB)?.greenComponent ?? 0) > 0.95)
        #expect(!artwork.prefersDarkCaption)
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
        let filled = AppIcon.croppedForFolderPreview(square, fillsTile: true)
        let filledRep = NSBitmapImageRep(cgImage: try #require(filled.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        #expect(filledRep.colorAt(x: 0, y: filledRep.pixelsHigh / 2)?.alphaComponent == 1)
        #expect(filledRep.colorAt(x: filledRep.pixelsWide - 1, y: filledRep.pixelsHigh / 2)?.alphaComponent == 1)
        #expect(filledRep.colorAt(x: 0, y: 0)?.alphaComponent == 0)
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
