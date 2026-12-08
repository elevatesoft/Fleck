#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @Suite("Theme surface propagation", .serialized)
  @MainActor
  struct ThemeSurfacePropagationTests {
    @Test func nativeWindowTracksPaletteOnAttachmentAndThemeChanges() {
      let applicationAppearance = NSApplication.shared.appearance
      let view = FleckWindowThemeView()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 480, height: 320),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      defer { window.contentView = nil; window.orderOut(nil) }
      let initial = snapshot(.monochrome, .dark)
      view.updateTheme(initial)
      window.backgroundColor = .purple
      window.appearance = NSAppearance(named: .aqua)
      window.contentView = view
      #expect(window.backgroundColor == initial.nsColor(.window))
      #expect(window.appearance?.name == .darkAqua)

      for family in FleckColorTheme.allCases {
        for appearance in [FleckThemeAppearance.light, .dark] {
          let theme = snapshot(family, appearance)
          view.updateTheme(theme)
          #expect(window.backgroundColor == theme.nsColor(.window))
          #expect(window.appearance?.name == (appearance == .dark ? .darkAqua : .aqua))
        }
      }
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = FleckThemeSnapshot.resolve(
          colorTheme: .monochrome, mode: appearance == .dark ? .dark : .light,
          systemAppearance: appearance, reduceTransparency: true, increasedContrast: true
        )
        view.updateTheme(theme)
        #expect(window.appearance?.name == (appearance == .dark ? .darkAqua : .aqua))
        #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (
          appearance == .dark ? .darkAqua : .aqua
        ))
        #expect(window.backgroundColor == theme.nsColor(.window) && window.isOpaque)
      }
      #expect(NSApplication.shared.appearance === applicationAppearance)
    }

    @Test func nativeGlassBackingTracksPaletteAndRestoresOpaquePolicyWithoutAThemeChange() {
      let view = FleckWindowThemeView()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 380, height: 300),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      defer { window.contentView = nil; window.orderOut(nil) }
      view.updateTheme(snapshot(.monochrome, .dark), usesOpaqueBackground: false)
      window.contentView = view
      #expect(window.backgroundColor == .clear && !window.isOpaque)
      for family in FleckColorTheme.allCases {
        for appearance in [FleckThemeAppearance.light, .dark] {
          let theme = snapshot(family, appearance)
          view.updateTheme(theme, usesOpaqueBackground: false)
          #expect(window.backgroundColor == .clear && !window.isOpaque)
          #expect(window.appearance?.name == (appearance == .dark ? .darkAqua : .aqua))
          view.updateTheme(theme, usesOpaqueBackground: true)
          #expect(window.backgroundColor == theme.nsColor(.window) && window.isOpaque)
          view.updateTheme(theme, usesOpaqueBackground: false)
          #expect(window.backgroundColor == .clear && !window.isOpaque)
        }
      }
    }

    @Test(arguments: [FleckThemeAppearance.light, .dark])
    func notesGlassStylesKeepNeutralAndDistinguishPaletteTints(
      _ appearance: FleckThemeAppearance
    ) throws {
      var neutralTints: Set<NSColor> = []
      for family in FleckColorTheme.allCases {
        let base = snapshot(family, appearance)
        let theme = NotesSolidPaint.resolve(family: family.rawValue, appearance: appearance)?
          .apply(to: base) ?? base
        let surface = try #require(FleckGlassSurface.resolve(
          theme: theme, appearance: .glass, material: .liquidGlass
        ))
        let tints = FleckMonochromeGlassStyle.allCases.map { surface.panelTint(for: $0) }
        #expect(Set(tints).count == 4)
        let neutral = surface.panelTint(for: .neutral)
        neutralTints.insert(neutral)
        if surface.isMonochrome {
          #expect(neutral == NSColor(hex: appearance == .light ? "#CBDDE1" : "#191C1F"))
        } else {
          #expect(neutral == theme.nsColor(.window).blended(withFraction: 0.16, of: theme.nsColor(.accent)))
          #expect(surface.panelTint(for: .frosted) == theme.nsColor(.window))
        }
      }
      #expect(neutralTints.count > 1)
    }

    @Test(arguments: FleckChromeAppearance.allCases)
    func notesBackgroundImagePreservesDetailAtFullOpacityAndClipsToPane(
      chrome: FleckChromeAppearance
    ) throws {
      let context = try #require(CGContext(
        data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      context.setFillColor(CGColor(red: 0.12, green: 0.23, blue: 0.9, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
      context.setFillColor(CGColor(red: 0.96, green: 0.43, blue: 0.18, alpha: 1))
      context.fill(CGRect(x: 80, y: 0, width: 80, height: 90))
      let image = try #require(context.makeImage())

      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = snapshot(.monochrome, appearance)
        let glass = try #require(FleckGlassSurface.resolve(
          theme: theme, appearance: .glass, material: .liquidGlass
        ))
        let source = NSBitmapImageRep(cgImage: image)
        for size in [CGSize(width: 380, height: 300), CGSize(width: 686, height: 436)] {
          func render(
            _ photo: CGImage?, opacity: Double, glassOpacity: Double = 0.55
          ) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: ZStack {
              theme.color(chrome == .glass ? .window : .editorOpaque)
              if chrome == .glass {
                glass.panel(style: .frosted, opacity: glassOpacity, cornerRadius: 16)
              }
              if let photo {
                NotesBackgroundPhoto(
                  image: photo, opacity: opacity, cornerRadius: 16, appearance: appearance, blur: 0, dim: 0
                )
              }
            }
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, appearance == .light ? .light : .dark))
            return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
          }
          let plain = try render(nil, opacity: 0)
          let hidden = try render(image, opacity: 0)
          let partial = try render(image, opacity: 0.60)
          let full = try render(image, opacity: 1)
          let withOpaqueGlass = try render(image, opacity: 1, glassOpacity: 1)
          let y = Int(size.height / 2), middle = Int(size.width / 2)
          #expect(plain.colorAt(x: 1, y: 1) == full.colorAt(x: 1, y: 1))
          let floor = NotesBackgroundPhoto.legibilityFloor
          let veil: CGFloat = appearance == .dark ? 0 : 1
          func veiled(_ component: CGFloat) -> CGFloat { component * (1 - floor) + veil * floor }
          for (x, sourceX) in [(2, 40), (middle - 4, 40), (middle + 4, 120)] {
            let expected = try #require(source.colorAt(x: sourceX, y: 45)?.usingColorSpace(.sRGB))
            let actual = try #require(full.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            #expect(abs(actual.redComponent - veiled(expected.redComponent)) < 0.05)
            #expect(abs(actual.greenComponent - veiled(expected.greenComponent)) < 0.05)
            #expect(abs(actual.blueComponent - veiled(expected.blueComponent)) < 0.05)
            #expect(plain.colorAt(x: x, y: y) == hidden.colorAt(x: x, y: y))
            #expect(plain.colorAt(x: x, y: y) != partial.colorAt(x: x, y: y))
            #expect(partial.colorAt(x: x, y: y) != full.colorAt(x: x, y: y))
            #expect(full.colorAt(x: x, y: y) == withOpaqueGlass.colorAt(x: x, y: y))
          }
        }
      }
    }

    @Test func wallpaperOpacityTracksTheSliderWithoutChangingOtherAdjustments() throws {
      let source = try #require(ImageRenderer(content: Color.white.frame(width: 64, height: 64)).cgImage)
      let reference = NotesBackgroundPhoto(image: source, opacity: 1, cornerRadius: 16, appearance: .dark)
      for opacity in [0.0, 0.25, 0.60, 1.0] {
        let wallpaper = NotesBackgroundPhoto(image: source, opacity: opacity, cornerRadius: 16, appearance: .dark)
        let renderer = ImageRenderer(content: wallpaper.frame(width: 100, height: 100))
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        let visibleOpacity = bitmap.colorAt(x: 50, y: 50)?.alphaComponent ?? 0
        #expect(abs(visibleOpacity - opacity) < 0.013)
        #expect(wallpaper.blurRadius == reference.blurRadius)
        #expect(wallpaper.veilOpacity == reference.veilOpacity)
      }
    }

    @Test(arguments: FleckThemeAppearance.allCases)
    func wallpaperKeepsALegibilityVeilThatFollowsTheAppearance(appearance: FleckThemeAppearance) throws {
      let photoColor: Color = appearance == .dark ? .white : .black
      let source = try #require(ImageRenderer(content: photoColor.frame(width: 64, height: 64)).cgImage)
      var previousVeil = 0.0
      var previousDistance: CGFloat = 0
      for dim in [0.0, 0.5, 1.0] {
        let wallpaper = NotesBackgroundPhoto(
          image: source, opacity: 1, cornerRadius: 0, appearance: appearance, blur: 0, dim: dim
        )
        #expect(wallpaper.veilOpacity >= NotesBackgroundPhoto.legibilityFloor)
        #expect(wallpaper.veilOpacity > previousVeil)
        previousVeil = wallpaper.veilOpacity
        let renderer = ImageRenderer(content: wallpaper.frame(width: 100, height: 100))
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        let center = try #require(bitmap.colorAt(x: 50, y: 50)?.usingColorSpace(.sRGB))
        let distanceFromPhoto = appearance == .dark ? 1 - center.redComponent : center.redComponent
        #expect(distanceFromPhoto >= NotesBackgroundPhoto.legibilityFloor * 0.5,
          "\(appearance), dim \(dim), got \(center)")
        #expect(distanceFromPhoto > previousDistance)
        previousDistance = distanceFromPhoto
      }
      #expect(NotesBackgroundPhoto(
        image: source, opacity: 1, cornerRadius: 0, appearance: appearance, blur: 0
      ).blurRadius == 0)
      #expect(NotesBackgroundPhoto(
        image: source, opacity: 1, cornerRadius: 0, appearance: appearance, blur: 1
      ).blurRadius == NotesBackgroundPhoto.maximumBlurRadius)
    }

    @Test func wallpaperFadeAndGrainStayInsideThePhoto() throws {
      let source = try #require(ImageRenderer(content: Color.white.frame(width: 64, height: 64)).cgImage)
      let faded = NotesBackgroundPhoto(
        image: source, opacity: 1, cornerRadius: 0, appearance: .dark, blur: 0, fade: 1
      )
      let fadedBitmap = NSBitmapImageRep(cgImage: try #require(
        ImageRenderer(content: faded.frame(width: 100, height: 100)).cgImage
      ))
      #expect((fadedBitmap.colorAt(x: 50, y: 5)?.alphaComponent ?? 0) > 0.98)
      #expect((fadedBitmap.colorAt(x: 50, y: 99)?.alphaComponent ?? 1) < 0.05)

      let grained = NotesBackgroundPhoto(
        image: source, opacity: 1, cornerRadius: 0, appearance: .dark, blur: 0, dim: 0, grain: true
      )
      let grainedBitmap = NSBitmapImageRep(cgImage: try #require(
        ImageRenderer(content: grained.frame(width: 100, height: 100)).cgImage
      ))
      var values = Set<Int>()
      for x in 10..<40 {
        let color = try #require(grainedBitmap.colorAt(x: x, y: 50)?.usingColorSpace(.sRGB))
        #expect(color.alphaComponent > 0.98)
        #expect(abs(color.redComponent - (1 - NotesBackgroundPhoto.legibilityFloor)) < 0.1)
        values.insert(Int((color.redComponent * 255).rounded()))
      }
      #expect(values.count > 3, "Grain should vary the photo slightly")
    }

    @Test(arguments: [0.55, 1.0], FleckMonochromeGlassStyle.allCases)
    func neutralThemeNotesInkStaysReadableOverExtremeImages(
      opacity: Double, style: FleckMonochromeGlassStyle
    ) throws {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = snapshot(.monochrome, appearance)
        let glass = try #require(FleckGlassSurface.resolve(
          theme: theme, appearance: .glass, material: .liquidGlass
        ))
        let source = try #require(CGContext(
          data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        source.setFillColor(appearance == .dark ? CGColor.white : CGColor.black)
        source.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let photo = try #require(source.makeImage())
        for chrome in FleckChromeAppearance.allCases {
          for imageOpacity in [0.2, 0.4, AppPreferences.defaultNotesGlassImageOpacity, 0.8, 1.0] {
            let wallpaper = NotesBackgroundPhoto(
              image: photo, opacity: imageOpacity, cornerRadius: 16, appearance: appearance
            )
            let renderer = ImageRenderer(content: ZStack {
              theme.color(chrome == .glass ? .window : .editorOpaque)
              if chrome == .glass {
                glass.panel(style: style, opacity: opacity, cornerRadius: 16)
              }
              wallpaper
            }
            .frame(width: 380, height: 300)
            .environment(\.colorScheme, appearance == .light ? .light : .dark))
            let composed = try #require(renderer.cgImage)
            let image = NSBitmapImageRep(cgImage: composed)
            let ink = theme.nsColor(.textPrimary)
            let halo: NSColor = appearance == .dark ? .black : .white
            for y in [60, 150, 240] {
              let backdrop = try #require(image.colorAt(x: 190, y: y))
              let coverage = try glyphCoverage(ink: ink, halo: halo, backdrop: backdrop)
              #expect(coverage.outline >= 0.85,
                "\(chrome), \(appearance), image opacity \(imageOpacity), y=\(y)")
              #expect(coverage.ink >= 0.95, "The contrast outline must not paint over the ink")
            }
          }
        }
      }
    }

    private func glyphCoverage(
      ink: NSColor, halo: NSColor, backdrop: NSColor
    ) throws -> (outline: Double, ink: Double) {
      let width = 216, height = 58
      let text = NSTextStorage(string: "Flight notes", attributes: [
        .font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: ink,
      ])
      let layout = NoteEditorLayoutManager()
      let container = NSTextContainer(size: NSSize(width: width / 2, height: height / 2))
      text.addLayoutManager(layout)
      layout.addTextContainer(container)
      let glyphs = layout.glyphRange(for: container)
      func render(halo: NSColor?, background: NSColor) throws -> NSBitmapImageRep {
        let bitmap = try #require(NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        background.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        context.cgContext.setShouldSmoothFonts(false)
        context.cgContext.setAllowsFontSmoothing(false)
        context.cgContext.translateBy(x: 0, y: CGFloat(height))
        context.cgContext.scaleBy(x: 2, y: -2)
        layout.photoInkHalo = halo
        layout.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: 4, y: 4))
        return bitmap
      }
      let outlined = try render(halo: halo, background: backdrop)
      let unoutlined = try render(halo: nil, background: backdrop)
      text.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: text.length))
      let plain = try render(halo: nil, background: .black)
      let clear = try #require(plain.colorAt(x: 0, y: 0))
      var edgePixels = 0
      var readablePixels = 0
      var inkPixels = 0
      var preservedPixels = 0
      for y in 1..<(height - 1) {
        for x in 1..<(width - 1) {
          let mask = try #require(plain.colorAt(x: x, y: y))
          if mask != clear {
            if mask.redComponent >= 0.98 {
              inkPixels += 1
              let before = try #require(unoutlined.colorAt(x: x, y: y))
              let after = try #require(outlined.colorAt(x: x, y: y))
              if abs(before.redComponent - after.redComponent) <= 0.03
                && abs(before.greenComponent - after.greenComponent) <= 0.03
                && abs(before.blueComponent - after.blueComponent) <= 0.03
              {
                preservedPixels += 1
              }
            }
            continue
          }
          guard plain.colorAt(x: x - 1, y: y) != clear || plain.colorAt(x: x + 1, y: y) != clear
            || plain.colorAt(x: x, y: y - 1) != clear || plain.colorAt(x: x, y: y + 1) != clear
          else { continue }
          let outline = try #require(outlined.colorAt(x: x, y: y))
          edgePixels += 1
          if FleckColorContrast.contrastRatio(ink, against: outline) >= 4.5 { readablePixels += 1 }
        }
      }
      try #require(edgePixels > 0 && inkPixels > 0)
      return (Double(readablePixels) / Double(edgePixels), Double(preservedPixels) / Double(inkPixels))
    }

    @Test(arguments: FleckChromeAppearance.allCases, [false, true])
    func hostedNotesShowContinuousWallpaperWithoutOverridingAccessibility(
      chrome: FleckChromeAppearance, pinned: Bool
    ) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let note = Note(title: "Wallpaper fixture", body: "A short note.")
      let store = LocalStore(rootURL: root)
      try #require(store.rootURL.resolvingSymlinksInPath() == root.resolvingSymlinksInPath())
      let state = AppState(
        store: store,
        saveOperation: { _, _, _, _ in .committed },
        agentProfileStore: AgentProfileStore(
          profilesURL: root.appendingPathComponent("AgentIntegrations/profiles.json"),
          secretStore: EventIPCSecretStore()
        )
      )
      await state.waitUntilInitialLoad()
      let deadline = ContinuousClock.now.advanced(by: .seconds(5))
      while state.isUpdatingNotesGlassBackground, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
      }
      try #require(!state.isUpdatingNotesGlassBackground)
      state.workspace = Workspace(notes: [note], selectedNoteID: note.id, folders: [])
      let source = try #require(ImageRenderer(content:
        Color(.sRGB, red: 0.92, green: 0.24, blue: 0.66, opacity: 1).frame(width: 64, height: 64)
      ).cgImage)
      let imageURL = root.appendingPathComponent("fixture.png")
      let data = try #require(NSBitmapImageRep(cgImage: source).representation(using: .png, properties: [:]))
      try data.write(to: imageURL)
      try await state.replaceNotesGlassBackground(with: imageURL)
      let imported = try #require(state.notesGlassBackgroundImage)
      state.updatePreferences {
        $0.theme = .dark
        $0.chromeAppearance = chrome
        $0.showFormattingBar = false
        $0.showDictationShortcutGuide = false
      }
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let panel = NotesPanel(dictationRuntime: runtime, isPinned: pinned, sizing: .container)
      let fixedTheme = snapshot(.monochrome, .dark)
      func panelRoot(_ reduceTransparency: Bool, _ contrast: ColorSchemeContrast) -> some View {
        FleckThemeTestRoot(state: state) {
          panel
            .environment(\.fleckThemeSnapshot, fixedTheme)
            .environment(\._accessibilityReduceTransparency, reduceTransparency)
            .environment(\._colorSchemeContrast, contrast)
        }
      }
      func editor(in view: NSView) -> NativeEditorDocumentView? {
        (view as? NativeEditorDocumentView) ?? view.subviews.lazy.compactMap(editor(in:)).first
      }
      let size = NSSize(width: 380, height: 300)
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: pinned ? [.titled, .resizable] : [.borderless], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      let host = NSHostingView(rootView: panelRoot(false, .standard))
      let photoOnly = NSHostingView(rootView: NotesBackgroundPhoto(
        image: imported, opacity: 1, cornerRadius: 0, appearance: .dark
      ).frame(width: size.width, height: size.height))
      window.contentView = host
      window.setContentSize(size)
      defer { window.contentView = nil; window.orderOut(nil) }

      do {
        let referenceWindow = NSWindow(
          contentRect: NSRect(origin: .zero, size: size),
          styleMask: [.borderless], backing: .buffered, defer: false
        )
        referenceWindow.isReleasedWhenClosed = false
        referenceWindow.contentView = photoOnly
        defer { referenceWindow.contentView = nil; referenceWindow.orderOut(nil) }
        photoOnly.layoutSubtreeIfNeeded()
        let reference = try #require(photoOnly.bitmapImageRepForCachingDisplay(in: photoOnly.bounds))
        photoOnly.cacheDisplay(in: photoOnly.bounds, to: reference)
        let expected = try #require(reference.colorAt(
          x: reference.pixelsWide / 2, y: reference.pixelsHigh / 2
        )?.usingColorSpace(.sRGB))

        func matchesPhoto(_ color: NSColor) -> Bool {
          abs(color.redComponent - expected.redComponent) < 0.035
            && abs(color.greenComponent - expected.greenComponent) < 0.035
            && abs(color.blueComponent - expected.blueComponent) < 0.035
        }

        for (opacity, reduceTransparency, contrast, showsPhoto): (Double, Bool, ColorSchemeContrast, Bool) in [
          (0, false, .standard, false), (1, false, .standard, true), (1, true, .standard, false),
          (1, false, .increased, false)
        ] {
          state.updatePreferences { $0.notesGlassImageOpacity = opacity }
          host.rootView = panelRoot(reduceTransparency, contrast)
          for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
          }
          let document = try #require(editor(in: host))
          let usesGlass = chrome == .glass && !reduceTransparency && contrast != .increased
          #expect(document.drawsCanvasBackground == (!usesGlass && !showsPhoto))
          #expect(window.isOpaque == !usesGlass)
          let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
          host.cacheDisplay(in: host.bounds, to: bitmap)
          let emptyRegion = try #require(bitmap.colorAt(
            x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh * 9 / 10
          )?.usingColorSpace(.sRGB))
          #expect(matchesPhoto(emptyRegion) == showsPhoto,
            "\(chrome), pinned \(pinned), opacity \(opacity), expected \(expected), got \(emptyRegion)")
          if showsPhoto {
            let title = host.convert(document.titleField.bounds, from: document.titleField)
            let x = Int((title.maxX - 24) / host.bounds.width * CGFloat(bitmap.pixelsWide))
            let titleY = title.midY / host.bounds.height
            let y = Int((host.isFlipped ? titleY : 1 - titleY) * CGFloat(bitmap.pixelsHigh))
            let besideTitle = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            #expect(matchesPhoto(besideTitle), "The title must not sit on a separate tinted band")
          }
        }
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    private func snapshot(_ family: FleckColorTheme, _ appearance: FleckThemeAppearance) -> FleckThemeSnapshot {
      .resolve(
        colorTheme: family, mode: appearance == .dark ? .dark : .light,
        systemAppearance: appearance, reduceTransparency: false, increasedContrast: false
      )
    }
  }
#endif
