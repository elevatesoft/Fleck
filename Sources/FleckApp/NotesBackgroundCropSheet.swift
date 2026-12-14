#if os(macOS)
  import AppKit
  import SwiftUI

  enum NotesBackgroundCropAspect: Hashable, CaseIterable, Identifiable {
    case free, original, window, wide, widescreen, standard, square

    var id: Self { self }

    var title: String {
      switch self {
      case .free: "Free"
      case .original: "Original"
      case .window: "Window"
      case .wide: "16:9"
      case .widescreen: "16:10"
      case .standard: "4:3"
      case .square: "1:1"
      }
    }

    func ratio(image: CGSize, window: CGSize) -> CGFloat? {
      switch self {
      case .free: nil
      case .original: image.width / image.height
      case .window: window.height > 0 ? window.width / window.height : nil
      case .wide: 16.0 / 9.0
      case .widescreen: 16.0 / 10.0
      case .standard: 4.0 / 3.0
      case .square: 1
      }
    }
  }

  struct NotesBackgroundCropHandle: OptionSet, Hashable {
    let rawValue: Int
    static let left = Self(rawValue: 1)
    static let right = Self(rawValue: 2)
    static let top = Self(rawValue: 4)
    static let bottom = Self(rawValue: 8)

    static let all: [Self] = [
      [.top, .left], [.top], [.top, .right], [.right],
      [.bottom, .right], [.bottom], [.bottom, .left], [.left],
    ]
  }

  enum NotesBackgroundCropGeometry {
    static func minimumSide(in bounds: CGSize) -> CGFloat {
      max(16, min(bounds.width, bounds.height) * 0.05)
    }

    static func fitted(_ rect: CGRect, ratio: CGFloat?, in bounds: CGSize) -> CGRect {
      guard let ratio, ratio > 0 else { return clamped(rect, in: bounds) }
      let area = max(rect.width * rect.height, 1)
      var width = (area * ratio).squareRoot()
      var height = width / ratio
      let scale = min(1, bounds.width / width, bounds.height / height)
      width *= scale
      height *= scale
      let fitted = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
      return moved(fitted, by: .zero, in: bounds)
    }

    static func moved(_ rect: CGRect, by translation: CGSize, in bounds: CGSize) -> CGRect {
      var result = rect.offsetBy(dx: translation.width, dy: translation.height)
      result.origin.x = min(max(result.minX, 0), bounds.width - result.width)
      result.origin.y = min(max(result.minY, 0), bounds.height - result.height)
      return result
    }

    static func resized(
      _ rect: CGRect, handle: NotesBackgroundCropHandle, by translation: CGSize,
      ratio: CGFloat?, in bounds: CGSize
    ) -> CGRect {
      let minimum = minimumSide(in: bounds)
      var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
      if handle.contains(.left) { minX = min(max(0, minX + translation.width), maxX - minimum) }
      if handle.contains(.right) { maxX = max(min(bounds.width, maxX + translation.width), minX + minimum) }
      if handle.contains(.top) { minY = min(max(0, minY + translation.height), maxY - minimum) }
      if handle.contains(.bottom) { maxY = max(min(bounds.height, maxY + translation.height), minY + minimum) }
      let free = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
      guard let ratio, ratio > 0 else { return free }

      let horizontal = handle.contains(.left) || handle.contains(.right)
      let vertical = handle.contains(.top) || handle.contains(.bottom)
      var width = free.width
      var height = free.height
      if horizontal && vertical {
        if width / height > ratio { height = width / ratio } else { width = height * ratio }
      } else if horizontal {
        height = width / ratio
      } else {
        width = height * ratio
      }

      let anchorX = handle.contains(.left) ? rect.maxX : handle.contains(.right) ? rect.minX : rect.midX
      let anchorY = handle.contains(.top) ? rect.maxY : handle.contains(.bottom) ? rect.minY : rect.midY
      let roomX = handle.contains(.left) ? anchorX : handle.contains(.right) ? bounds.width - anchorX
        : 2 * min(anchorX, bounds.width - anchorX)
      let roomY = handle.contains(.top) ? anchorY : handle.contains(.bottom) ? bounds.height - anchorY
        : 2 * min(anchorY, bounds.height - anchorY)
      let scale = min(1, roomX / width, roomY / height)
      width *= scale
      height *= scale
      if width < minimum || height < minimum {
        let grow = max(minimum / max(width, 1), minimum / max(height, 1))
        width *= grow
        height *= grow
      }

      let x = handle.contains(.left) ? anchorX - width : handle.contains(.right) ? anchorX : anchorX - width / 2
      let y = handle.contains(.top) ? anchorY - height : handle.contains(.bottom) ? anchorY : anchorY - height / 2
      return clamped(CGRect(x: x, y: y, width: width, height: height), in: bounds)
    }

    static func clamped(_ rect: CGRect, in bounds: CGSize) -> CGRect {
      let width = min(rect.width, bounds.width)
      let height = min(rect.height, bounds.height)
      return moved(CGRect(x: rect.minX, y: rect.minY, width: width, height: height), by: .zero, in: bounds)
    }
  }

  struct NotesBackgroundCropRequest: Identifiable {
    let id = UUID()
    let image: CGImage
    let crop: CGRect?
  }

  struct NotesBackgroundCropSheet: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    let request: NotesBackgroundCropRequest
    let windowSize: CGSize
    let onApply: (CGRect) -> Void
    let onCancel: () -> Void

    @State private var crop: CGRect
    @State private var aspect: NotesBackgroundCropAspect = .free
    @State private var undoStack: [(CGRect, NotesBackgroundCropAspect)] = []
    @State private var redoStack: [(CGRect, NotesBackgroundCropAspect)] = []
    @State private var dragOrigin: CGRect?

    init(
      request: NotesBackgroundCropRequest, windowSize: CGSize,
      onApply: @escaping (CGRect) -> Void, onCancel: @escaping () -> Void
    ) {
      self.request = request
      self.windowSize = windowSize
      self.onApply = onApply
      self.onCancel = onCancel
      _crop = State(initialValue: request.crop ?? CGRect(origin: .zero, size: Self.size(of: request.image)))
    }

    private static func size(of image: CGImage) -> CGSize {
      CGSize(width: image.width, height: image.height)
    }

    private var imageSize: CGSize { Self.size(of: request.image) }
    private var ratio: CGFloat? { aspect.ratio(image: imageSize, window: windowSize) }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline) {
          Text("Crop background")
            .font(uiFont.font(size: 14, weight: .semibold))
            .foregroundStyle(theme.color(.textPrimary))
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Text("\(Int(crop.width.rounded())) × \(Int(crop.height.rounded()))")
            .font(uiFont.font(size: 12))
            .monospacedDigit()
            .foregroundStyle(theme.color(.caption))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)

        canvas
          .frame(width: 640, height: 400)
          .padding(.horizontal, 20)

        toolbar
          .padding(.leading, 16)
          .padding(.trailing, 20)
          .padding(.top, 12)

        HStack(spacing: 8) {
          Spacer()
          Button("Cancel", action: onCancel)
            .keyboardShortcut(.cancelAction)
            .buttonStyle(NotesBackgroundCropButtonStyle(prominent: false))
          Button("Apply") { onApply(crop.integral) }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(NotesBackgroundCropButtonStyle(prominent: true))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 18)
      }
      .frame(width: 680)
      .background(theme.color(.card))
    }

    private var canvas: some View {
      GeometryReader { proxy in
        let scale = min(proxy.size.width / imageSize.width, proxy.size.height / imageSize.height)
        let shown = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let origin = CGPoint(x: (proxy.size.width - shown.width) / 2, y: (proxy.size.height - shown.height) / 2)
        let frame = CGRect(
          x: origin.x + crop.minX * scale, y: origin.y + crop.minY * scale,
          width: crop.width * scale, height: crop.height * scale
        )
        ZStack(alignment: .topLeading) {
          Image(decorative: request.image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: shown.width, height: shown.height)
            .offset(x: origin.x, y: origin.y)
          Path { path in
            path.addRect(CGRect(origin: origin, size: shown))
            path.addRect(frame)
          }
          .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
          .allowsHitTesting(false)
          cropFrame(frame)
          ForEach(NotesBackgroundCropHandle.all, id: \.rawValue) { handle in
            handleView(handle, frame: frame, scale: scale)
          }
        }
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(moveGesture(frame: frame, scale: scale))
      }
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .accessibilityElement()
      .accessibilityLabel("Crop area")
      .accessibilityValue("\(Int(crop.width.rounded())) by \(Int(crop.height.rounded())) pixels")
    }

    private func cropFrame(_ frame: CGRect) -> some View {
      ZStack {
        Rectangle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1)
        Path { path in
          for step in 1...2 {
            let x = frame.width * CGFloat(step) / 3
            let y = frame.height * CGFloat(step) / 3
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: frame.height))
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: frame.width, y: y))
          }
        }
        .stroke(Color.white.opacity(dragOrigin == nil ? 0.22 : 0.4), lineWidth: 1)
      }
      .frame(width: frame.width, height: frame.height)
      .offset(x: frame.minX, y: frame.minY)
      .allowsHitTesting(false)
    }

    private func handleView(_ handle: NotesBackgroundCropHandle, frame: CGRect, scale: CGFloat) -> some View {
      let isCorner = handle.contains(.left) != handle.contains(.right) && handle.contains(.top) != handle.contains(.bottom)
      let x = handle.contains(.left) ? frame.minX : handle.contains(.right) ? frame.maxX : frame.midX
      let y = handle.contains(.top) ? frame.minY : handle.contains(.bottom) ? frame.maxY : frame.midY
      let hit: CGFloat = 22
      return ZStack {
        if isCorner {
          Path { path in
            let arm: CGFloat = 14
            let dx: CGFloat = handle.contains(.left) ? 1 : -1
            let dy: CGFloat = handle.contains(.top) ? 1 : -1
            let corner = CGPoint(x: hit / 2 - dx * 1.5, y: hit / 2 - dy * 1.5)
            path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
          }
          .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
        } else {
          let horizontal = handle == .top || handle == .bottom
          Capsule()
            .fill(Color.white)
            .frame(width: horizontal ? 18 : 3, height: horizontal ? 3 : 18)
        }
      }
      .frame(width: hit, height: hit)
      .contentShape(Rectangle())
      .position(x: x, y: y)
      .gesture(resizeGesture(handle, scale: scale))
      .onHover { inside in
        guard inside else { NSCursor.arrow.set(); return }
        if handle == .left || handle == .right {
          NSCursor.resizeLeftRight.set()
        } else if handle == .top || handle == .bottom {
          NSCursor.resizeUpDown.set()
        } else {
          NSCursor.crosshair.set()
        }
      }
    }

    private func moveGesture(frame: CGRect, scale: CGFloat) -> some Gesture {
      DragGesture(minimumDistance: 1)
        .onChanged { value in
          if dragOrigin == nil {
            guard frame.contains(value.startLocation) else { return }
            dragOrigin = crop
          }
          guard let start = dragOrigin else { return }
          crop = NotesBackgroundCropGeometry.moved(
            start, by: CGSize(width: value.translation.width / scale, height: value.translation.height / scale),
            in: imageSize
          )
        }
        .onEnded { _ in finishDrag() }
    }

    private func resizeGesture(_ handle: NotesBackgroundCropHandle, scale: CGFloat) -> some Gesture {
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          if dragOrigin == nil { dragOrigin = crop }
          guard let start = dragOrigin else { return }
          crop = NotesBackgroundCropGeometry.resized(
            start, handle: handle,
            by: CGSize(width: value.translation.width / scale, height: value.translation.height / scale),
            ratio: ratio, in: imageSize
          )
        }
        .onEnded { _ in finishDrag() }
    }

    private func finishDrag() {
      if let start = dragOrigin, start != crop { record(start, aspect) }
      dragOrigin = nil
    }

    private func record(_ rect: CGRect, _ aspect: NotesBackgroundCropAspect) {
      undoStack.append((rect, aspect))
      redoStack.removeAll()
    }

    private var toolbar: some View {
      HStack(spacing: 2) {
        iconButton("arrow.uturn.backward", label: "Undo", disabled: undoStack.isEmpty) {
          guard let (rect, previous) = undoStack.popLast() else { return }
          redoStack.append((crop, aspect))
          crop = rect
          aspect = previous
        }
        .keyboardShortcut("z", modifiers: .command)
        iconButton("arrow.uturn.forward", label: "Redo", disabled: redoStack.isEmpty) {
          guard let (rect, next) = redoStack.popLast() else { return }
          undoStack.append((crop, aspect))
          crop = rect
          aspect = next
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        Rectangle()
          .fill(theme.color(.border))
          .frame(width: 1, height: 16)
          .padding(.horizontal, 6)
          .accessibilityHidden(true)
        ForEach(NotesBackgroundCropAspect.allCases) { option in
          aspectChip(option)
        }
        Spacer(minLength: 0)
      }
    }

    private func aspectChip(_ option: NotesBackgroundCropAspect) -> some View {
      let isSelected = option == aspect
      let shape = RoundedRectangle(cornerRadius: 7)
      return Button {
        guard option != aspect else { return }
        record(crop, aspect)
        aspect = option
        crop = NotesBackgroundCropGeometry.fitted(crop, ratio: ratio, in: imageSize)
      } label: {
        Text(option.title)
          .font(uiFont.font(size: 12, weight: .medium))
          .foregroundStyle(isSelected ? theme.color(.textPrimary) : theme.color(.textSecondary))
          .padding(.horizontal, 10)
          .frame(height: 26)
          .background(isSelected ? theme.color(.selectionFill) : .clear, in: shape)
          .fleckHoverFill(in: shape)
          .contentShape(shape)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("\(option.title) aspect ratio")
      .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func iconButton(
      _ systemName: String, label: String, disabled: Bool, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Image(systemName: systemName)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(theme.color(.textSecondary))
          .frame(width: 26, height: 26)
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 7))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .opacity(disabled ? 0.4 : 1)
      .help(label)
      .accessibilityLabel(label)
    }
  }

  private struct NotesBackgroundCropButtonStyle: ButtonStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 7)
      let colors = SettingsPaperStyle.primaryButtonColors(theme, highlighted: false, pressed: configuration.isPressed)
      return configuration.label
        .font(uiFont.font(size: 13, weight: prominent ? .semibold : .medium))
        .foregroundStyle(prominent ? Color(nsColor: colors.ink) : theme.color(.textSecondary))
        .padding(.horizontal, prominent ? 14 : 12)
        .frame(height: 28)
        .background(prominent ? Color(nsColor: colors.fill) : .clear, in: shape)
        .fleckHoverFill(in: shape)
        .opacity(configuration.isPressed && !prominent ? 0.7 : 1)
        .contentShape(shape)
    }
  }
#endif
