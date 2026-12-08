#if os(macOS)
  import CoreGraphics
  import FleckCore
  import SwiftUI

  struct NotesBackgroundPhoto: View {
    static let legibilityFloor = 0.18
    static let maximumVeil = 0.85
    static let maximumBlurRadius: CGFloat = 20
    static let grainOpacity = 0.12

    let image: CGImage
    let opacity: Double
    let cornerRadius: CGFloat
    let appearance: FleckThemeAppearance
    var blur = AppPreferences.defaultNotesBackgroundBlur
    var dim = AppPreferences.defaultNotesBackgroundDim
    var fade = AppPreferences.defaultNotesBackgroundFade
    var grain = false

    var blurRadius: CGFloat { Self.maximumBlurRadius * CGFloat(Self.unit(blur)) }
    var veilOpacity: Double { Self.legibilityFloor + (Self.maximumVeil - Self.legibilityFloor) * Self.unit(dim) }
    var veilColor: Color { appearance == .dark ? .black : .white }

    var body: some View {
      GeometryReader { geometry in
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let bleed = 20 + blurRadius * 3
        let scale = max((geometry.size.width + bleed) / width, (geometry.size.height + bleed) / height)
        Image(decorative: image, scale: 1)
          .resizable()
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
