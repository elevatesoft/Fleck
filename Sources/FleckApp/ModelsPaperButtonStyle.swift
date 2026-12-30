#if os(macOS)
  import SwiftUI

  struct ModelsPaperButtonStyle: ButtonStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      return configuration.label
        .font(.system(size: 12))
        .lineLimit(1)
        .foregroundStyle(paint.title)
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(configuration.isPressed ? paint.controlPressed : paint.control, in: shape)
        .overlay { shape.strokeBorder(paint.controlEdge) }
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(shape)
    }
  }
#endif
