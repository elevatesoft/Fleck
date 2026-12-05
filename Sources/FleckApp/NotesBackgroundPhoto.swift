#if os(macOS)
  import CoreGraphics
  import SwiftUI

  struct NotesBackgroundPhoto: View {
    let image: CGImage
    let opacity: Double
    let cornerRadius: CGFloat

    var blurRadius: CGFloat { 1 + 2.2 * (1 - opacity) }
    var shading: Double { 0.03 + 0.12 * (1 - opacity) }

    var body: some View {
      GeometryReader { geometry in
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let bleed: CGFloat = 20
        let scale = max((geometry.size.width + bleed) / width, (geometry.size.height + bleed) / height)
        Image(decorative: image, scale: 1)
          .resizable()
          .frame(width: width * scale, height: height * scale)
          .blur(radius: blurRadius)
          .colorMultiply(Color(white: 1 - shading))
          .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
      }
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .circular))
      .opacity(opacity)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
#endif
