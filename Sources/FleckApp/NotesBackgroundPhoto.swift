#if os(macOS)
  import AppKit
  import CoreGraphics
  import FleckCore
  import Foundation
  import SwiftUI

  struct NotesBackgroundStyle: Equatable {
    var opacity: Double
    var blur: Double
    var dim: Double
    var fade: Double
    var grain: Bool

    init(preferences: AppPreferences) {
      opacity = preferences.notesGlassImageOpacity
      blur = preferences.notesBackgroundBlur
      dim = preferences.notesBackgroundDim
      fade = preferences.notesBackgroundFade
      grain = preferences.notesBackgroundGrain
    }

    func apply(to preferences: inout AppPreferences) {
      preferences.notesGlassImageOpacity = opacity
      preferences.notesBackgroundBlur = blur
      preferences.notesBackgroundDim = dim
      preferences.notesBackgroundFade = fade
      preferences.notesBackgroundGrain = grain
    }
  }

  @MainActor
  final class NotesBackgroundPreview: ObservableObject {
    @Published private(set) var style: NotesBackgroundStyle?
    private let commitDelay: Duration
    private var commitTask: Task<Void, Never>?

    init(commitDelay: Duration = .milliseconds(300)) {
      self.commitDelay = commitDelay
    }

    func propose(_ style: NotesBackgroundStyle, commit: @escaping @MainActor (NotesBackgroundStyle) -> Void) {
      self.style = style
      commitTask?.cancel()
      let delay = commitDelay
      commitTask = Task { [weak self] in
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, let self, let pending = self.style else { return }
        commit(pending)
        self.style = nil
        self.commitTask = nil
      }
    }

    func discard() {
      commitTask?.cancel()
      commitTask = nil
      style = nil
    }
  }

  struct NotesBackgroundLayer: View {
    let base: NotesBackgroundPhoto
    @ObservedObject var preview: NotesBackgroundPreview

    var body: some View {
      if let style = preview.style {
        NotesBackgroundPhoto(
          image: base.image, opacity: style.opacity, cornerRadius: base.cornerRadius,
          appearance: base.appearance, blur: style.blur, dim: style.dim, fade: style.fade, grain: style.grain,
          customContrast: base.customContrast
        )
      } else {
        base
      }
    }
  }

  struct NotesBackgroundPhoto: View {
    static let legibilityFloor = 0.18
    static let maximumVeil = 0.85
    static let maximumBlurRadius: CGFloat = 20
    static let grainOpacity = 0.12
    static let lightInkBackdropCeiling = 0.183
    static let darkInkBackdropFloor = 0.33

    let image: CGImage
    let opacity: Double
    let cornerRadius: CGFloat
    let appearance: FleckThemeAppearance
    var blur = AppPreferences.defaultNotesBackgroundBlur
    var dim = AppPreferences.defaultNotesBackgroundDim
    var fade = AppPreferences.defaultNotesBackgroundFade
    var grain = false
    var customContrast: CustomContrast? = nil

    struct CustomContrast: Equatable {
      let backdrop: Double
      let textInk: Double
      let linkInk: Double

      init?(_ theme: FleckThemeSnapshot) {
        guard !theme.customColorRoles.isDisjoint(with: [.editorOpaque, .textPrimary, .link]) else { return nil }
        let canvas = theme.nsColor(.editorOpaque)
        backdrop = FleckColorContrast.luminance(canvas)
        textInk = FleckColorContrast.luminance(theme.nsColor(.textPrimary))
        linkInk = FleckColorContrast.luminance(FleckColorContrast.accessibleForeground(
          NSColor(hex: theme.noteLinkInkHex) ?? theme.nsColor(.accent), against: canvas
        ))
      }

      func veil(low: Double, high: Double, opacity: Double) -> (dark: Bool, amount: Double) {
        let background = backdrop * (1 - opacity)
        let brightest = background + high * opacity
        let darkest = background + low * opacity
        let darkScale = high * opacity
        let lightScale = (1 - low) * opacity
        func darkNeed(_ ink: Double, contrast: Double) -> Double {
          max(0, (brightest - ((ink + 0.05) / contrast - 0.05)) / max(0.0001, darkScale))
        }
        func lightNeed(_ ink: Double, contrast: Double) -> Double {
          max(0, ((ink + 0.05) * contrast - 0.05 - darkest) / max(0.0001, lightScale))
        }
        let maxVeil = NotesBackgroundPhoto.maximumVeil
        let textDark = darkNeed(textInk, contrast: 4.5)
        let textLight = lightNeed(textInk, contrast: 4.5)
        let dark = max(textDark, min(textDark + 0.12, darkNeed(linkInk, contrast: 3)))
        let light = max(textLight, min(textLight + 0.12, lightNeed(linkInk, contrast: 3)))
        if min(dark, light) <= maxVeil { return (dark <= light, min(dark, light)) }
        let darkContrast = (textInk + 0.05) / (brightest - darkScale * maxVeil + 0.05)
        let lightContrast = (darkest + lightScale * maxVeil + 0.05) / (textInk + 0.05)
        return (darkContrast >= lightContrast, maxVeil)
      }
    }

    var blurRadius: CGFloat { Self.maximumBlurRadius * CGFloat(Self.unit(blur)) }
    var chosenVeil: Double { Self.legibilityFloor + (Self.maximumVeil - Self.legibilityFloor) * Self.unit(dim) }
    var legibilityVeil: Double {
      if let customVeil { return customVeil.amount }
      return Self.legibilityVeil(
        photoLuminance: NotesBackgroundLuminance.highlight(of: image),
        opacity: Self.unit(opacity), appearance: appearance
      )
    }
    var veilOpacity: Double { min(Self.maximumVeil, 1 - (1 - chosenVeil) * (1 - legibilityVeil)) }
    var veilColor: Color { (customVeil?.dark ?? (appearance == .dark)) ? .black : .white }

    private var customVeil: (dark: Bool, amount: Double)? {
      guard let customContrast, opacity > 0 else { return nil }
      let bounds = NotesBackgroundLuminance.bounds(of: image)
      return customContrast.veil(low: bounds.lowerBound, high: bounds.upperBound, opacity: Self.unit(opacity))
    }

    static func legibilityVeil(
      photoLuminance: Double, opacity: Double, appearance: FleckThemeAppearance
    ) -> Double {
      guard opacity > 0 else { return 0 }
      let photo = min(1, max(0, photoLuminance))
      let required: Double
      if appearance == .dark {
        let surface = 0.02
        let allowed = (lightInkBackdropCeiling - (1 - opacity) * surface) / opacity
        required = photo > allowed ? 1 - allowed / photo : 0
      } else {
        let surface = 0.9
        let needed = (darkInkBackdropFloor - (1 - opacity) * surface) / opacity
        required = photo < needed && photo < 1 ? (needed - photo) / (1 - photo) : 0
      }
      return min(1, max(0, required))
    }

    var body: some View {
      GeometryReader { geometry in
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let bleed = 20 + blurRadius * 3
        let scale = max((geometry.size.width + bleed) / width, (geometry.size.height + bleed) / height)
        let display = NotesBackgroundDisplayImage.prepared(image)
        Image(decorative: display, scale: 1)
          .resizable()
          .interpolation(.medium)
          .frame(width: width * scale, height: height * scale)
          .blur(radius: blurRadius)
          .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
      }
      .overlay { veilColor.opacity(veilOpacity) }
      .overlay {
        if grain, let tile = NotesBackgroundGrain.tile {
          Image(decorative: tile, scale: 2)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(Self.grainOpacity)
        }
      }
      .mask { fadeMask }
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .circular))
      .compositingGroup()
      .opacity(opacity)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }

    @ViewBuilder
    private var fadeMask: some View {
      let fade = Self.unit(fade)
      if fade > 0 {
        LinearGradient(stops: [
          .init(color: .black, location: 0),
          .init(color: .black, location: 0.3),
          .init(color: .black.opacity(1 - fade), location: 1),
        ], startPoint: .top, endPoint: .bottom)
      } else {
        Color.black
      }
    }

    private static func unit(_ value: Double) -> Double {
      value.isFinite ? min(1, max(0, value)) : 0
    }
  }

  enum NotesBackgroundDisplayImage {
    static let maximumEdge = 1_280
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (source: CGImage, display: CGImage)?

    static func prepared(_ image: CGImage) -> CGImage {
      lock.lock()
      defer { lock.unlock() }
      if let cached, cached.source === image { return cached.display }
      let display = downsampled(image) ?? image
      cached = (image, display)
      return display
    }

    private static func downsampled(_ image: CGImage) -> CGImage? {
      let longest = max(image.width, image.height)
      guard longest > maximumEdge else { return image }
      let scale = Double(maximumEdge) / Double(longest)
      let width = max(1, Int((Double(image.width) * scale).rounded()))
      let height = max(1, Int((Double(image.height) * scale).rounded()))
      guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
      else { return nil }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return context.makeImage()
    }
  }

  enum NotesBackgroundLuminance {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (image: CGImage, range: ClosedRange<Double>)?

    static func highlight(of image: CGImage) -> Double {
      bounds(of: image).upperBound
    }

    static func bounds(of image: CGImage) -> ClosedRange<Double> {
      lock.lock()
      defer { lock.unlock() }
      if let cached, cached.image === image { return cached.range }
      let luminance = measure(image)
      cached = (image, luminance)
      return luminance
    }

    private static func measure(_ image: CGImage) -> ClosedRange<Double> {
      let side = 24
      var pixels = [UInt8](repeating: 0, count: side * side * 4)
      let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
        else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return true
      }
      guard drawn else { return 0...1 }
      func linear(_ value: UInt8) -> Double {
        let c = Double(value) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
      }
      var values = [Double]()
      values.reserveCapacity(side * side)
      for index in stride(from: 0, to: pixels.count, by: 4) {
        values.append(0.2126 * linear(pixels[index]) + 0.7152 * linear(pixels[index + 1])
          + 0.0722 * linear(pixels[index + 2]))
      }
      values.sort()
      let last = Double(values.count - 1)
      return values[Int(last * 0.2)]...values[Int(last * 0.8)]
    }
  }

  enum NotesBackgroundGrain {
    static let tile: CGImage? = {
      let size = 128
      var state: UInt32 = 0x9E37_79B9
      var pixels = [UInt8](repeating: 0, count: size * size)
      for index in pixels.indices {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        pixels[index] = UInt8(truncatingIfNeeded: state >> 24)
      }
      guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
      return CGImage(
        width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
      )
    }()
  }
#endif
