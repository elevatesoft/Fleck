#if os(macOS)
  import AppKit
  import SwiftUI

  enum SettingsPaperGlyph: View {
    case search, general, appearance, shortcuts, dictation, models, vocabulary, agents, about
    case sidebar, back, forward, folder

    static func image(_ glyph: SettingsPaperGlyph, size: CGFloat, color: NSColor) -> NSImage {
      NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        let scale = size / 24
        var transform = CGAffineTransform(scaleX: scale, y: scale)
        guard let scaled = glyph.outline.cgPath.copy(using: &transform) else { return false }
        let path = NSBezierPath(cgPath: scaled)
        path.lineWidth = 2 * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
        return true
      }
    }

    var body: some View {
      let size: CGFloat = switch self {
      case .folder, .back, .forward: 16
      default: 18
      }
      outline
        .strokedPath(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .applying(CGAffineTransform(scaleX: size / 24, y: size / 24))
        .fill(.foreground)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var outline: Path {
      var path = Path()
      func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
      func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
      func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        move(x1, y1)
        line(x2, y2)
      }
      func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
      }
      func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        path.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
          cornerSize: CGSize(width: 2, height: 2))
      }
      func arc(_ radius: CGFloat, _ x: CGFloat, _ y: CGFloat, clockwise: Bool) {
        guard let start = path.currentPoint else { return }
        let dx = (x - start.x) / 2
        let dy = (y - start.y) / 2
        let halfChord = hypot(dx, dy)
        guard halfChord > 0 else { return }
        let radius = max(radius, halfChord)
        let factor = sqrt(max(0, radius * radius - halfChord * halfChord)) / halfChord
          * (clockwise ? 1 : -1)
        let cx = (start.x + x) / 2 - dy * factor
        let cy = (start.y + y) / 2 + dx * factor
        let span = 2 * asin(min(1, halfChord / radius))
        path.addRelativeArc(center: CGPoint(x: cx, y: cy), radius: radius,
          startAngle: .radians(Double(atan2(start.y - cy, start.x - cx))),
          delta: .radians(Double(clockwise ? span : -span)))
      }
      switch self {
      case .search:
        circle(11, 11, 8)
        line(21, 21, 16.7, 16.7)
      case .general:
        move(12.22, 2)
        line(11.78, 2)
        arc(2, 9.78, 4, clockwise: false)
        line(9.78, 4.18)
        arc(2, 8.78, 5.91, clockwise: true)
        line(8.35, 6.16)
        arc(2, 6.35, 6.16, clockwise: true)
        line(6.2, 6.08)
        arc(2, 3.47, 6.81, clockwise: false)
        line(3.25, 7.19)
        arc(2, 3.98, 9.92, clockwise: false)
        line(4.13, 10.02)
        arc(2, 5.13, 11.74, clockwise: true)
        line(5.13, 12.25)
        arc(2, 4.13, 13.99, clockwise: true)
        line(3.98, 14.08)
        arc(2, 3.25, 16.81, clockwise: false)
        line(3.47, 17.19)
        arc(2, 6.2, 17.92, clockwise: false)
        line(6.35, 17.84)
        arc(2, 8.35, 17.84, clockwise: true)
        line(8.78, 18.09)
        arc(2, 9.78, 19.82, clockwise: true)
        line(9.78, 20)
        arc(2, 11.78, 22, clockwise: false)
        line(12.22, 22)
        arc(2, 14.22, 20, clockwise: false)
        line(14.22, 19.82)
        arc(2, 15.22, 18.09, clockwise: true)
        line(15.65, 17.84)
        arc(2, 17.65, 17.84, clockwise: true)
        line(17.8, 17.92)
        arc(2, 20.53, 17.19, clockwise: false)
        line(20.75, 16.8)
        arc(2, 20.02, 14.07, clockwise: false)
        line(19.87, 13.99)
        arc(2, 18.87, 12.25, clockwise: true)
        line(18.87, 11.75)
        arc(2, 19.87, 10.01, clockwise: true)
        line(20.02, 9.92)
        arc(2, 20.75, 7.19, clockwise: false)
        line(20.53, 6.81)
        arc(2, 17.8, 6.08, clockwise: false)
        line(17.65, 6.16)
        arc(2, 15.65, 6.16, clockwise: true)
        line(15.22, 5.91)
        arc(2, 14.22, 4.18, clockwise: true)
        line(14.22, 4)
        arc(2, 12.22, 2, clockwise: false)
        path.closeSubpath()
        circle(12, 12, 3)
      case .appearance:
        circle(12, 12, 10)
        move(12, 18)
        arc(6, 12, 6, clockwise: false)
        path.closeSubpath()
      case .shortcuts:
        rect(2, 4, 20, 16)
        for (x, y) in [(10.0, 8.0), (12, 12), (14, 8), (16, 12), (18, 8), (6, 8), (8, 12)] {
          line(x, y, x + 0.01, y)
        }
        line(7, 16, 17, 16)
      case .dictation:
        move(12, 2)
        arc(3, 9, 5, clockwise: false)
        line(9, 12)
        arc(3, 15, 12, clockwise: false)
        line(15, 5)
        arc(3, 12, 2, clockwise: false)
        path.closeSubpath()
        move(19, 10)
        line(19, 12)
        arc(7, 5, 12, clockwise: true)
        line(5, 10)
        line(12, 19, 12, 22)
      case .models:
        move(15, 2)
        line(6, 2)
        arc(2, 4, 4, clockwise: false)
        line(4, 20)
        arc(2, 6, 22, clockwise: false)
        line(18, 22)
        arc(2, 20, 20, clockwise: false)
        line(20, 7)
        path.closeSubpath()
        move(14, 2)
        line(14, 6)
        arc(2, 16, 8, clockwise: false)
        line(20, 8)
        line(10, 9, 8, 9)
        line(16, 13, 8, 13)
        line(16, 17, 8, 17)
      case .vocabulary:
        line(10, 13, 14, 13)
        line(12, 6, 12, 13)
        move(16, 8)
        line(16, 6)
        line(8, 6)
        line(8, 8)
        move(4, 19.5)
        line(4, 4.5)
        arc(2.5, 6.5, 2, clockwise: true)
        line(19, 2)
        arc(1, 20, 3, clockwise: true)
        line(20, 21)
        arc(1, 19, 22, clockwise: true)
        line(6.5, 22)
        arc(1, 6.5, 17, clockwise: true)
        line(20, 17)
      case .agents:
        move(9.937, 15.5)
        arc(2, 8.5, 14.063, clockwise: false)
        line(2.365, 12.481)
        arc(0.5, 2.365, 11.519, clockwise: true)
        line(8.5, 9.936)
        arc(2, 9.937, 8.5, clockwise: false)
        line(11.519, 2.365)
        arc(0.5, 12.482, 2.365, clockwise: true)
        line(14.063, 8.5)
        arc(2, 15.5, 9.937, clockwise: false)
        line(21.635, 11.518)
        arc(0.5, 21.635, 12.482, clockwise: true)
        line(15.5, 14.063)
        arc(2, 14.063, 15.5, clockwise: false)
        line(12.481, 21.635)
        arc(0.5, 11.518, 21.635, clockwise: true)
        path.closeSubpath()
        line(20, 3, 20, 7)
        line(22, 5, 18, 5)
        line(4, 17, 4, 19)
        line(5, 18, 3, 18)
      case .about:
        circle(12, 12, 10)
        line(12, 16, 12, 12)
        line(12, 8, 12.01, 8)
      case .sidebar:
        rect(3, 3, 18, 18)
        line(9, 3, 9, 21)
      case .back:
        move(15, 18)
        line(9, 12)
        line(15, 6)
      case .forward:
        move(9, 18)
        line(15, 12)
        line(9, 6)
      case .folder:
        move(20, 20)
        arc(2, 22, 18, clockwise: false)
        line(22, 8)
        arc(2, 20, 6, clockwise: false)
        line(12.1, 6)
        arc(2, 10.41, 5.1, clockwise: true)
        line(9.6, 3.9)
        arc(2, 7.93, 3, clockwise: false)
        line(4, 3)
        arc(2, 2, 5, clockwise: false)
        line(2, 18)
        arc(2, 4, 20, clockwise: false)
        path.closeSubpath()
      }
      return path
    }
  }
#endif
