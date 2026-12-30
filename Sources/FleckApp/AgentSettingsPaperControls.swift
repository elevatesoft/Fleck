#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import SwiftUI

  enum AgentSettingsPaper {
    static func button(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3A3A3A")!), fallback: .raised, theme: theme)
    }
    static func buttonEdge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#505050")!), fallback: .border, theme: theme)
    }
    static func primary(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#DEDEDC")!), fallback: .accent, theme: theme)
    }
    static func codeFill(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#202020")!), fallback: .window, theme: theme)
    }
    static func codeEdge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3C3C3C")!), fallback: .border, theme: theme)
    }
    static func sheetFill(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#252525")!), fallback: .card, theme: theme)
    }
    static func sheetFooter(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#282828")!), fallback: .sidebar, theme: theme)
    }
  }

  /// Draws an SVG elliptical arc using endpoint parameterization.
  private func addAgentsPaperArc(
    _ path: inout Path,
    rx: CGFloat,
    ry: CGFloat,
    rotation: CGFloat,
    largeArc: Bool,
    sweep: Bool,
    to end: CGPoint
  ) {
    guard let start = path.currentPoint else {
      path.move(to: end)
      return
    }
    let radiusX = abs(rx)
    let radiusY = abs(ry)
    guard radiusX > 0, radiusY > 0 else {
      path.addLine(to: end)
      return
    }
    let phi = rotation * .pi / 180
    let cosPhi = cos(phi)
    let sinPhi = sin(phi)
    let dx = (start.x - end.x) / 2
    let dy = (start.y - end.y) / 2
    let x1 = cosPhi * dx + sinPhi * dy
    let y1 = -sinPhi * dx + cosPhi * dy
    let lambda = x1 * x1 / (radiusX * radiusX) + y1 * y1 / (radiusY * radiusY)
    let scale = lambda > 1 ? sqrt(lambda) : 1
    let rx2 = radiusX * scale
    let ry2 = radiusY * scale
    let denominator = rx2 * rx2 * y1 * y1 + ry2 * ry2 * x1 * x1
    let numerator = max(
      0,
      rx2 * rx2 * ry2 * ry2 - rx2 * rx2 * y1 * y1 - ry2 * ry2 * x1 * x1
    )
    let coefficient = (largeArc == sweep ? -1 : 1)
      * (denominator == 0 ? 0 : sqrt(numerator / denominator))
    let centerX = coefficient * (rx2 * y1 / ry2)
    let centerY = coefficient * (-ry2 * x1 / rx2)
    let cx = cosPhi * centerX - sinPhi * centerY + (start.x + end.x) / 2
    let cy = sinPhi * centerX + cosPhi * centerY + (start.y + end.y) / 2
    let startAngle = atan2((start.y - cy) / ry2, (start.x - cx) / rx2)
    let endAngle = atan2((end.y - cy) / ry2, (end.x - cx) / rx2)
    var delta = endAngle - startAngle
    if sweep, delta < 0 { delta += 2 * .pi }
    if !sweep, delta > 0 { delta -= 2 * .pi }
    let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
    let step = delta / CGFloat(segments)
    let handle = 4.0 / 3.0 * tan(step / 4)

    func point(_ angle: CGFloat) -> CGPoint {
      CGPoint(
        x: cx + rx2 * cos(angle) * cosPhi - ry2 * sin(angle) * sinPhi,
        y: cy + rx2 * cos(angle) * sinPhi + ry2 * sin(angle) * cosPhi
      )
    }
    func derivative(_ angle: CGFloat) -> CGPoint {
      CGPoint(
        x: -rx2 * sin(angle) * cosPhi - ry2 * cos(angle) * sinPhi,
        y: -rx2 * sin(angle) * sinPhi + ry2 * cos(angle) * cosPhi
      )
    }

    var theta = startAngle
    for _ in 0..<segments {
      let next = theta + step
      let from = point(theta)
      let to = point(next)
      let fromSlope = derivative(theta)
      let toSlope = derivative(next)
      path.addCurve(
        to: to,
        control1: CGPoint(
          x: from.x + handle * fromSlope.x,
          y: from.y + handle * fromSlope.y
        ),
        control2: CGPoint(
          x: to.x - handle * toSlope.x,
          y: to.y - handle * toSlope.y
        )
      )
      theta = next
    }
  }

  struct AgentPaperPathShape: Shape {
    let path: Path
    let viewBox: CGFloat

    func path(in rect: CGRect) -> Path {
      path.applying(.init(scaleX: rect.width / viewBox, y: rect.height / viewBox))
    }
  }

  struct AgentPaperStrokeIcon: View {
    let path: Path
    var viewBox: CGFloat = 24
    let size: CGFloat
    let svgLineWidth: CGFloat
    let color: Color

    var body: some View {
      AgentPaperPathShape(path: path, viewBox: viewBox)
        .stroke(
          color,
          style: StrokeStyle(
            lineWidth: svgLineWidth * size / viewBox,
            lineCap: .round,
            lineJoin: .round
          )
        )
        .frame(width: size, height: size)
    }
  }

  struct AgentPaperChevron: View {
    enum Direction {
      case right, down
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.agentsConnectPalette) private var inheritedPalette
    let direction: Direction
    var size: CGFloat = 14
    var color: Color? = nil

    var body: some View {
      AgentPaperStrokeIcon(
        path: direction == .right ? Self.rightPath : Self.downPath,
        size: size,
        svgLineWidth: 2,
        color: color ?? palette.tertiaryText
      )
    }

    private var palette: AgentsConnectPalette {
      inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
    }

    private static let rightPath = Path { p in
      p.move(to: CGPoint(x: 9, y: 18))
      p.addLine(to: CGPoint(x: 15, y: 12))
      p.addLine(to: CGPoint(x: 9, y: 6))
    }

    private static let downPath = Path { p in
      p.move(to: CGPoint(x: 6, y: 9))
      p.addLine(to: CGPoint(x: 12, y: 15))
      p.addLine(to: CGPoint(x: 18, y: 9))
    }
  }

  struct AgentPaperSortChevron: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.agentsConnectPalette) private var inheritedPalette
    var size: CGFloat = 12

    var body: some View {
      AgentPaperStrokeIcon(
        path: Self.path,
        size: size,
        svgLineWidth: 2,
        color: palette.secondaryText
      )
    }

    private var palette: AgentsConnectPalette {
      inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
    }

    private static let path = Path { p in
      p.move(to: CGPoint(x: 7, y: 15))
      p.addLine(to: CGPoint(x: 12, y: 20))
      p.addLine(to: CGPoint(x: 17, y: 15))
      p.move(to: CGPoint(x: 7, y: 9))
      p.addLine(to: CGPoint(x: 12, y: 4))
      p.addLine(to: CGPoint(x: 17, y: 9))
    }
  }

  struct AgentPaperCopyIcon: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.agentsConnectPalette) private var inheritedPalette
    var size: CGFloat = 13

    var body: some View {
      let color = palette.secondaryText
      ZStack {
        AgentPaperPathShape(
          path: Path(roundedRect: CGRect(x: 9, y: 9, width: 12, height: 12), cornerRadius: 2),
          viewBox: 24
        )
        .stroke(color, style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
        AgentPaperPathShape(path: Self.outerPath, viewBox: 24)
          .stroke(color, style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
      }
      .frame(width: size, height: size)
    }

    private var palette: AgentsConnectPalette {
      inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
    }

    private static let outerPath = Path { p in
      p.move(to: CGPoint(x: 5, y: 15))
      p.addLine(to: CGPoint(x: 5, y: 5))
      addAgentsPaperArc(&p, rx: 2, ry: 2, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 7, y: 3))
      p.addLine(to: CGPoint(x: 17, y: 3))
    }
  }

  struct AgentSettingsPaperProviderMark: View {
    enum Kind {
      case cursor, visualStudioCode, claude, codex
      case openCode, antigravity, githubCopilot, other
    }

    let kind: Kind

    static var cursor: Self { Self(kind: .cursor) }
    static var visualStudioCode: Self { Self(kind: .visualStudioCode) }
    static var claude: Self { Self(kind: .claude) }
    static var codex: Self { Self(kind: .codex) }
    static var openCode: Self { Self(kind: .openCode) }
    static var antigravity: Self { Self(kind: .antigravity) }
    static var githubCopilot: Self { Self(kind: .githubCopilot) }
    static var other: Self { Self(kind: .other) }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.agentsConnectPalette) private var inheritedPalette

    var body: some View {
      let palette = inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
      switch kind {
      case .cursor:
        AgentPaperPathShape(path: Self.cursorPath, viewBox: 24)
          .fill(palette.markText, style: FillStyle(eoFill: true))
          .frame(width: 22, height: 22)
      case .visualStudioCode:
        ZStack {
          AgentPaperPathShape(path: Self.visualStudioCodePath1, viewBox: 32)
            .fill(Color(nsColor: NSColor(hex: "#0065A9")!))
          AgentPaperPathShape(path: Self.visualStudioCodePath2, viewBox: 32)
            .fill(Color(nsColor: NSColor(hex: "#007ACC")!))
          AgentPaperPathShape(path: Self.visualStudioCodePath3, viewBox: 32)
            .fill(Color(nsColor: NSColor(hex: "#1F9CF0")!))
        }
        .frame(width: 22, height: 22)
      case .claude:
        AgentPaperPathShape(path: Self.claudePath, viewBox: 24)
          .fill(Color(nsColor: NSColor(hex: "#D97757")!))
          .frame(width: 21, height: 21)
      case .codex:
        AgentPaperPathShape(path: Self.codexPath, viewBox: 24)
          .fill(palette.markText)
          .frame(width: 21, height: 21)
      case .openCode:
        AgentPaperPathShape(path: Self.openCodePath, viewBox: 24)
          .fill(palette.markText, style: FillStyle(eoFill: true))
          .frame(width: 18, height: 18)
      case .githubCopilot:
        AgentPaperPathShape(path: Self.githubCopilotPath, viewBox: 24)
          .fill(palette.markText)
          .frame(width: 22, height: 22)
      case .antigravity:
        ZStack {
          AgentPaperPathShape(path: Self.antigravityPath, viewBox: 24)
            .fill(Color(nsColor: NSColor(hex: "#3186FF")!))
          AgentPaperPathShape(path: Self.antigravityPath, viewBox: 24)
            .fill(
              RadialGradient(
                stops: [
                  .init(color: Color(nsColor: NSColor(hex: "#F9A03F")!), location: 0),
                  .init(color: Color(nsColor: NSColor(hex: "#F9A03F")!).opacity(0), location: 1),
                ],
                center: UnitPoint(x: 12.0 / 24, y: 0.5 / 24),
                startRadius: 0,
                endRadius: 8
              )
            )
          AgentPaperPathShape(path: Self.antigravityPath, viewBox: 24)
            .fill(
              RadialGradient(
                stops: [
                  .init(color: Color(nsColor: NSColor(hex: "#A8D34A")!), location: 0),
                  .init(color: Color(nsColor: NSColor(hex: "#3FBF6A")!), location: 0.55),
                  .init(color: Color(nsColor: NSColor(hex: "#3FBF6A")!).opacity(0), location: 1),
                ],
                center: UnitPoint(x: 5.5 / 24, y: 7.5 / 24),
                startRadius: 0,
                endRadius: 9
              )
            )
          AgentPaperPathShape(path: Self.antigravityPath, viewBox: 24)
            .fill(
              RadialGradient(
                stops: [
                  .init(color: Color(nsColor: NSColor(hex: "#F25C4B")!), location: 0),
                  .init(color: Color(nsColor: NSColor(hex: "#F25C4B")!).opacity(0), location: 1),
                ],
                center: UnitPoint(x: 18.0 / 24, y: 7.5 / 24),
                startRadius: 0,
                endRadius: 9
              )
            )
        }
        .frame(width: 30, height: 30)
      case .other:
        ZStack {
          AgentPaperPathShape(path: Self.otherCirclePath, viewBox: 24)
            .stroke(
              palette.secondaryText,
              style: StrokeStyle(lineWidth: 1.5 * 22 / 24, lineCap: .round, lineJoin: .round)
            )
          AgentPaperPathShape(path: Self.otherDotsPath, viewBox: 24)
            .fill(palette.secondaryText)
        }
        .frame(width: 22, height: 22)
      }
    }

    private static let cursorPath = Path { p in
      p.move(to: CGPoint(x: 22.106, y: 5.68))
      p.addLine(to: CGPoint(x: 12.5, y: 0.135))
      addAgentsPaperArc(&p, rx: 0.998, ry: 0.998, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 11.502, y: 0.135))
      p.addLine(to: CGPoint(x: 1.893, y: 5.68))
      addAgentsPaperArc(&p, rx: 0.84, ry: 0.84, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 1.474, y: 6.406))
      p.addLine(to: CGPoint(x: 1.474, y: 17.592))
      p.addCurve(to: CGPoint(x: 1.894, y: 18.319), control1: CGPoint(x: 1.474, y: 17.892), control2: CGPoint(x: 1.634, y: 18.169))
      p.addLine(to: CGPoint(x: 11.501, y: 23.866))
      addAgentsPaperArc(&p, rx: 0.999, ry: 0.999, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 12.499, y: 23.866))
      p.addLine(to: CGPoint(x: 22.107, y: 18.319))
      addAgentsPaperArc(&p, rx: 0.84, ry: 0.84, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 22.527, y: 17.592))
      p.addLine(to: CGPoint(x: 22.527, y: 6.407))
      addAgentsPaperArc(&p, rx: 0.84, ry: 0.84, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 22.107, y: 5.681))
      p.closeSubpath()
      p.move(to: CGPoint(x: 21.503, y: 6.856))
      p.addLine(to: CGPoint(x: 12.228, y: 22.92))
      p.addCurve(to: CGPoint(x: 12, y: 22.859), control1: CGPoint(x: 12.165, y: 23.028), control2: CGPoint(x: 12, y: 22.984))
      p.addLine(to: CGPoint(x: 12, y: 12.34))
      addAgentsPaperArc(&p, rx: 0.59, ry: 0.59, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 11.705, y: 11.83))
      p.addLine(to: CGPoint(x: 2.595, y: 6.57))
      p.addCurve(to: CGPoint(x: 2.657, y: 6.342), control1: CGPoint(x: 2.488, y: 6.508), control2: CGPoint(x: 2.532, y: 6.342))
      p.addLine(to: CGPoint(x: 21.207, y: 6.342))
      p.addCurve(to: CGPoint(x: 21.503, y: 6.856), control1: CGPoint(x: 21.471, y: 6.342), control2: CGPoint(x: 21.635, y: 6.628))
      p.closeSubpath()
    }

    private static let visualStudioCodePath1 = Path { p in
      p.move(to: CGPoint(x: 29.01, y: 5.03))
      p.addLine(to: CGPoint(x: 23.244, y: 2.254))
      addAgentsPaperArc(&p, rx: 1.74, ry: 1.74, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 21.255, y: 2.592))
      p.addLine(to: CGPoint(x: 2.38, y: 19.8))
      addAgentsPaperArc(&p, rx: 1.166, ry: 1.166, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 2.3, y: 21.447))
      p.addCurve(to: CGPoint(x: 2.377, y: 21.524), control1: CGPoint(x: 2.3247, y: 21.4737), control2: CGPoint(x: 2.3503, y: 21.4993))
      p.addLine(to: CGPoint(x: 3.918, y: 22.924))
      addAgentsPaperArc(&p, rx: 1.165, ry: 1.165, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 5.407, y: 22.99))
      p.addLine(to: CGPoint(x: 28.142, y: 5.75))
      addAgentsPaperArc(&p, rx: 1.158, ry: 1.158, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 30, y: 6.672))
      p.addLine(to: CGPoint(x: 30, y: 6.605))
      addAgentsPaperArc(&p, rx: 1.75, ry: 1.75, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 29.01, y: 5.03))
    }

    private static let visualStudioCodePath2 = Path { p in
      p.move(to: CGPoint(x: 29.01, y: 26.97))
      p.addLine(to: CGPoint(x: 23.244, y: 29.747))
      addAgentsPaperArc(&p, rx: 1.745, ry: 1.745, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 21.255, y: 29.409))
      p.addLine(to: CGPoint(x: 2.38, y: 12.2))
      addAgentsPaperArc(&p, rx: 1.166, ry: 1.166, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 2.3, y: 10.553))
      p.addCurve(to: CGPoint(x: 2.377, y: 10.476), control1: CGPoint(x: 2.3247, y: 10.5263), control2: CGPoint(x: 2.3503, y: 10.5007))
      p.addLine(to: CGPoint(x: 3.918, y: 9.076))
      addAgentsPaperArc(&p, rx: 1.165, ry: 1.165, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 5.41, y: 9.01))
      p.addLine(to: CGPoint(x: 28.142, y: 26.25))
      addAgentsPaperArc(&p, rx: 1.158, ry: 1.158, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 30, y: 25.328))
      p.addLine(to: CGPoint(x: 30, y: 25.4))
      addAgentsPaperArc(&p, rx: 1.75, ry: 1.75, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 29.01, y: 26.97))
    }

    private static let visualStudioCodePath3 = Path { p in
      p.move(to: CGPoint(x: 23.244, y: 29.747))
      addAgentsPaperArc(&p, rx: 1.745, ry: 1.745, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 21.255, y: 29.409))
      addAgentsPaperArc(&p, rx: 1.025, ry: 1.025, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 23, y: 28.684))
      p.addLine(to: CGPoint(x: 23, y: 3.316))
      addAgentsPaperArc(&p, rx: 1.024, ry: 1.024, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 21.251, y: 2.592))
      addAgentsPaperArc(&p, rx: 1.74, ry: 1.74, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 23.24, y: 2.253))
      p.addLine(to: CGPoint(x: 29.005, y: 5.025))
      addAgentsPaperArc(&p, rx: 1.75, ry: 1.75, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 30, y: 6.6))
      p.addLine(to: CGPoint(x: 30, y: 25.4))
      addAgentsPaperArc(&p, rx: 1.75, ry: 1.75, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 29.009, y: 26.976))
      p.closeSubpath()
    }

    private static let claudePath = Path { p in
      p.move(to: CGPoint(x: 4.714, y: 15.956))
      p.addLine(to: CGPoint(x: 9.431, y: 13.309))
      p.addLine(to: CGPoint(x: 9.51, y: 13.0783))
      p.addLine(to: CGPoint(x: 9.431, y: 12.9508))
      p.addLine(to: CGPoint(x: 9.2003, y: 12.9508))
      p.addLine(to: CGPoint(x: 8.411, y: 12.9022))
      p.addLine(to: CGPoint(x: 5.715, y: 12.8293))
      p.addLine(to: CGPoint(x: 3.378, y: 12.7322))
      p.addLine(to: CGPoint(x: 1.113, y: 12.6108))
      p.addLine(to: CGPoint(x: 0.5423, y: 12.4893))
      p.addLine(to: CGPoint(x: 0.008, y: 11.7851))
      p.addLine(to: CGPoint(x: 0.063, y: 11.4329))
      p.addLine(to: CGPoint(x: 0.543, y: 11.1111))
      p.addLine(to: CGPoint(x: 1.229, y: 11.1721))
      p.addLine(to: CGPoint(x: 2.747, y: 11.2753))
      p.addLine(to: CGPoint(x: 5.024, y: 11.4331))
      p.addLine(to: CGPoint(x: 6.675, y: 11.5303))
      p.addLine(to: CGPoint(x: 9.122, y: 11.7853))
      p.addLine(to: CGPoint(x: 9.5106, y: 11.7853))
      p.addLine(to: CGPoint(x: 9.5652, y: 11.6274))
      p.addLine(to: CGPoint(x: 9.4316, y: 11.5303))
      p.addLine(to: CGPoint(x: 9.3284, y: 11.4331))
      p.addLine(to: CGPoint(x: 6.973, y: 9.836))
      p.addLine(to: CGPoint(x: 4.423, y: 8.148))
      p.addLine(to: CGPoint(x: 3.087, y: 7.1766))
      p.addLine(to: CGPoint(x: 2.3645, y: 6.6848))
      p.addLine(to: CGPoint(x: 2.0002, y: 6.2234))
      p.addLine(to: CGPoint(x: 1.8424, y: 5.2154))
      p.addLine(to: CGPoint(x: 2.4981, y: 4.4929))
      p.addLine(to: CGPoint(x: 3.3781, y: 5.0999))
      p.addLine(to: CGPoint(x: 3.6031, y: 5.7069))
      p.addLine(to: CGPoint(x: 4.4961, y: 6.3929))
      p.addLine(to: CGPoint(x: 6.4021, y: 7.8679))
      p.addLine(to: CGPoint(x: 8.8911, y: 9.7019))
      p.addLine(to: CGPoint(x: 9.2554, y: 10.0049))
      p.addLine(to: CGPoint(x: 9.4011, y: 9.9017))
      p.addLine(to: CGPoint(x: 9.4191, y: 9.8289))
      p.addLine(to: CGPoint(x: 9.2551, y: 9.5556))
      p.addLine(to: CGPoint(x: 7.9011, y: 7.1086))
      p.addLine(to: CGPoint(x: 6.4561, y: 4.6196))
      p.addLine(to: CGPoint(x: 5.8126, y: 3.5876))
      p.addLine(to: CGPoint(x: 5.6426, y: 2.9682))
      p.addCurve(to: CGPoint(x: 5.5394, y: 2.2397), control1: CGPoint(x: 5.5819, y: 2.7132), control2: CGPoint(x: 5.5394, y: 2.5008))
      p.addLine(to: CGPoint(x: 6.287, y: 0.134))
      p.addLine(to: CGPoint(x: 6.7, y: 0))
      p.addLine(to: CGPoint(x: 7.6957, y: 0.134))
      p.addLine(to: CGPoint(x: 8.1147, y: 0.498))
      p.addLine(to: CGPoint(x: 8.7339, y: 1.913))
      p.addLine(to: CGPoint(x: 9.7359, y: 4.141))
      p.addLine(to: CGPoint(x: 11.2899, y: 7.171))
      p.addLine(to: CGPoint(x: 11.7452, y: 8.07))
      p.addLine(to: CGPoint(x: 11.9881, y: 8.902))
      p.addLine(to: CGPoint(x: 12.0791, y: 9.157))
      p.addLine(to: CGPoint(x: 12.237, y: 9.157))
      p.addLine(to: CGPoint(x: 12.237, y: 9.0113))
      p.addLine(to: CGPoint(x: 12.3645, y: 7.3053))
      p.addLine(to: CGPoint(x: 12.6015, y: 5.2103))
      p.addLine(to: CGPoint(x: 12.8322, y: 2.5143))
      p.addLine(to: CGPoint(x: 12.9111, y: 1.7554))
      p.addLine(to: CGPoint(x: 13.2871, y: 0.8447))
      p.addLine(to: CGPoint(x: 14.0341, y: 0.3529))
      p.addLine(to: CGPoint(x: 14.6171, y: 0.6322))
      p.addLine(to: CGPoint(x: 15.0971, y: 1.3182))
      p.addLine(to: CGPoint(x: 14.4291, y: 1.7612))
      p.addLine(to: CGPoint(x: 14.1438, y: 3.6132))
      p.addLine(to: CGPoint(x: 13.5852, y: 6.5152))
      p.addLine(to: CGPoint(x: 13.2209, y: 8.4582))
      p.addLine(to: CGPoint(x: 13.4334, y: 8.4582))
      p.addLine(to: CGPoint(x: 13.6763, y: 8.2153))
      p.addLine(to: CGPoint(x: 14.6593, y: 6.9103))
      p.addLine(to: CGPoint(x: 16.3103, y: 4.8463))
      p.addLine(to: CGPoint(x: 17.0389, y: 4.0267))
      p.addLine(to: CGPoint(x: 17.8889, y: 3.1221))
      p.addLine(to: CGPoint(x: 18.4349, y: 2.691))
      p.addLine(to: CGPoint(x: 19.4669, y: 2.691))
      p.addLine(to: CGPoint(x: 20.2259, y: 3.82))
      p.addLine(to: CGPoint(x: 19.8859, y: 4.986))
      p.addLine(to: CGPoint(x: 18.8229, y: 6.334))
      p.addLine(to: CGPoint(x: 17.9425, y: 7.475))
      p.addLine(to: CGPoint(x: 16.6795, y: 9.175))
      p.addLine(to: CGPoint(x: 15.8902, y: 10.535))
      p.addLine(to: CGPoint(x: 15.9632, y: 10.6443))
      p.addLine(to: CGPoint(x: 16.1512, y: 10.626))
      p.addLine(to: CGPoint(x: 19.0042, y: 10.019))
      p.addLine(to: CGPoint(x: 20.5462, y: 9.7396))
      p.addLine(to: CGPoint(x: 22.3862, y: 9.4239))
      p.addLine(to: CGPoint(x: 23.2182, y: 9.8125))
      p.addLine(to: CGPoint(x: 24.1282, y: 10.2075))
      p.addLine(to: CGPoint(x: 23.8004, y: 11.0145))
      p.addLine(to: CGPoint(x: 21.8334, y: 11.5005))
      p.addLine(to: CGPoint(x: 19.5264, y: 11.9619))
      p.addLine(to: CGPoint(x: 16.0904, y: 12.7755))
      p.addLine(to: CGPoint(x: 15.6654, y: 12.8055))
      p.addLine(to: CGPoint(x: 16.1514, y: 12.8665))
      p.addLine(to: CGPoint(x: 17.6994, y: 13.0122))
      p.addLine(to: CGPoint(x: 18.3614, y: 13.0486))
      p.addLine(to: CGPoint(x: 19.9824, y: 13.0486))
      p.addLine(to: CGPoint(x: 23.0004, y: 13.2733))
      p.addLine(to: CGPoint(x: 23.7894, y: 13.7953))
      p.addLine(to: CGPoint(x: 24.2634, y: 14.4329))
      p.addLine(to: CGPoint(x: 23.4734, y: 14.9189))
      p.addLine(to: CGPoint(x: 22.2594, y: 15.5382))
      p.addLine(to: CGPoint(x: 20.6204, y: 15.1496))
      p.addLine(to: CGPoint(x: 16.7954, y: 14.2389))
      p.addLine(to: CGPoint(x: 15.4844, y: 13.911))
      p.addLine(to: CGPoint(x: 15.3022, y: 13.911))
      p.addLine(to: CGPoint(x: 15.3022, y: 14.0203))
      p.addLine(to: CGPoint(x: 16.3952, y: 15.0893))
      p.addLine(to: CGPoint(x: 18.3982, y: 16.8983))
      p.addLine(to: CGPoint(x: 20.9052, y: 19.2293))
      p.addLine(to: CGPoint(x: 21.0327, y: 19.8063))
      p.addLine(to: CGPoint(x: 20.7109, y: 20.2613))
      p.addLine(to: CGPoint(x: 20.3709, y: 20.2127))
      p.addLine(to: CGPoint(x: 18.1669, y: 18.5557))
      p.addLine(to: CGPoint(x: 17.3169, y: 17.8089))
      p.addLine(to: CGPoint(x: 15.3919, y: 16.1879))
      p.addLine(to: CGPoint(x: 15.2644, y: 16.1879))
      p.addLine(to: CGPoint(x: 15.2644, y: 16.3579))
      p.addLine(to: CGPoint(x: 15.7076, y: 17.0079))
      p.addLine(to: CGPoint(x: 18.0516, y: 20.5289))
      p.addLine(to: CGPoint(x: 18.173, y: 21.6099))
      p.addLine(to: CGPoint(x: 18.003, y: 21.9619))
      p.addLine(to: CGPoint(x: 17.3959, y: 22.1739))
      p.addLine(to: CGPoint(x: 16.728, y: 22.0525))
      p.addLine(to: CGPoint(x: 15.356, y: 20.1275))
      p.addLine(to: CGPoint(x: 14.38, y: 17.959))
      p.addLine(to: CGPoint(x: 13.239, y: 16.016))
      p.addLine(to: CGPoint(x: 13.0993, y: 16.095))
      p.addLine(to: CGPoint(x: 12.4253, y: 23.35))
      p.addLine(to: CGPoint(x: 12.1097, y: 23.72))
      p.addLine(to: CGPoint(x: 11.3811, y: 23.999))
      p.addLine(to: CGPoint(x: 10.774, y: 23.5376))
      p.addLine(to: CGPoint(x: 10.4522, y: 22.7908))
      p.addLine(to: CGPoint(x: 10.7742, y: 21.3158))
      p.addLine(to: CGPoint(x: 11.1628, y: 19.3908))
      p.addLine(to: CGPoint(x: 11.4785, y: 17.8608))
      p.addLine(to: CGPoint(x: 11.7635, y: 15.9608))
      p.addLine(to: CGPoint(x: 11.9335, y: 15.3294))
      p.addLine(to: CGPoint(x: 11.9214, y: 15.2869))
      p.addLine(to: CGPoint(x: 11.7817, y: 15.3049))
      p.addLine(to: CGPoint(x: 10.3487, y: 17.2719))
      p.addLine(to: CGPoint(x: 8.1687, y: 20.2169))
      p.addLine(to: CGPoint(x: 6.4447, y: 22.0629))
      p.addLine(to: CGPoint(x: 6.0319, y: 22.2269))
      p.addLine(to: CGPoint(x: 5.3155, y: 21.8565))
      p.addLine(to: CGPoint(x: 5.3825, y: 21.1947))
      p.addLine(to: CGPoint(x: 5.7835, y: 20.6058))
      p.addLine(to: CGPoint(x: 8.1695, y: 17.5698))
      p.addLine(to: CGPoint(x: 9.6085, y: 15.6878))
      p.addLine(to: CGPoint(x: 10.5375, y: 14.6008))
      p.addLine(to: CGPoint(x: 10.5313, y: 14.4429))
      p.addLine(to: CGPoint(x: 10.4767, y: 14.4429))
      p.addLine(to: CGPoint(x: 4.1387, y: 18.5589))
      p.addLine(to: CGPoint(x: 3.0097, y: 18.7046))
      p.addLine(to: CGPoint(x: 2.524, y: 18.2492))
      p.addLine(to: CGPoint(x: 2.585, y: 17.5025))
      p.addLine(to: CGPoint(x: 2.816, y: 17.2596))
      p.addLine(to: CGPoint(x: 4.722, y: 15.9486))
      p.closeSubpath()
    }

    private static let codexPath = Path { p in
      p.move(to: CGPoint(x: 22.282, y: 9.821))
      addAgentsPaperArc(&p, rx: 5.985, ry: 5.985, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 21.7663, y: 4.91))
      addAgentsPaperArc(&p, rx: 6.046, ry: 6.046, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 15.2563, y: 2.01))
      addAgentsPaperArc(&p, rx: 6.065, ry: 6.065, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 4.981, y: 4.182))
      addAgentsPaperArc(&p, rx: 5.985, ry: 5.985, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 0.983, y: 7.082))
      addAgentsPaperArc(&p, rx: 6.046, ry: 6.046, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 1.7257, y: 14.179))
      addAgentsPaperArc(&p, rx: 5.98, ry: 5.98, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 2.2367, y: 19.09))
      addAgentsPaperArc(&p, rx: 6.051, ry: 6.051, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 8.7517, y: 21.99))
      addAgentsPaperArc(&p, rx: 5.985, ry: 5.985, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 13.26, y: 24))
      addAgentsPaperArc(&p, rx: 6.056, ry: 6.056, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 19.032, y: 19.794))
      addAgentsPaperArc(&p, rx: 5.989, ry: 5.989, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 23.03, y: 16.894))
      addAgentsPaperArc(&p, rx: 6.056, ry: 6.056, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 22.2825, y: 9.821))
      p.closeSubpath()
      p.move(to: CGPoint(x: 13.26, y: 22.429))
      addAgentsPaperArc(&p, rx: 4.476, ry: 4.476, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 10.384, y: 21.388))
      p.addLine(to: CGPoint(x: 10.5259, y: 21.3076))
      p.addLine(to: CGPoint(x: 15.3039, y: 18.5496))
      addAgentsPaperArc(&p, rx: 0.7948, ry: 0.795, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 15.6966, y: 17.8683))
      p.addLine(to: CGPoint(x: 15.6966, y: 11.1313))
      p.addLine(to: CGPoint(x: 17.7166, y: 12.3003))
      addAgentsPaperArc(&p, rx: 0.071, ry: 0.071, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 17.7546, y: 12.3523))
      p.addLine(to: CGPoint(x: 17.7546, y: 17.9353))
      addAgentsPaperArc(&p, rx: 4.504, ry: 4.504, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 13.2596, y: 22.4293))
      p.closeSubpath()
      p.move(to: CGPoint(x: 3.599, y: 18.304))
      addAgentsPaperArc(&p, rx: 4.471, ry: 4.471, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 3.0644, y: 15.29))
      p.addLine(to: CGPoint(x: 3.2064, y: 15.375))
      p.addLine(to: CGPoint(x: 7.9894, y: 18.133))
      addAgentsPaperArc(&p, rx: 0.7712, ry: 0.771, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 8.77, y: 18.133))
      p.addLine(to: CGPoint(x: 14.613, y: 14.764))
      p.addLine(to: CGPoint(x: 14.613, y: 17.096))
      addAgentsPaperArc(&p, rx: 0.804, ry: 0.08, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 14.281, y: 17.158))
      p.addLine(to: CGPoint(x: 9.74, y: 19.95))
      addAgentsPaperArc(&p, rx: 4.499, ry: 4.499, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 3.599, y: 18.304))
      p.closeSubpath()
      p.move(to: CGPoint(x: 2.341, y: 7.896))
      addAgentsPaperArc(&p, rx: 4.485, ry: 4.485, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 4.706, y: 5.923))
      p.addLine(to: CGPoint(x: 4.706, y: 11.6))
      addAgentsPaperArc(&p, rx: 0.7664, ry: 0.766, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 5.0939, y: 12.277))
      p.addLine(to: CGPoint(x: 10.9079, y: 15.631))
      p.addLine(to: CGPoint(x: 8.8879, y: 16.8))
      addAgentsPaperArc(&p, rx: 0.757, ry: 0.076, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 8.8169, y: 16.8))
      p.addLine(to: CGPoint(x: 3.9869, y: 14.013))
      addAgentsPaperArc(&p, rx: 4.504, ry: 4.504, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 2.341, y: 7.872))
      p.closeSubpath()
      p.move(to: CGPoint(x: 18.937, y: 11.752))
      p.addLine(to: CGPoint(x: 13.104, y: 8.364))
      p.addLine(to: CGPoint(x: 15.119, y: 7.2))
      addAgentsPaperArc(&p, rx: 0.757, ry: 0.076, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 15.19, y: 7.2))
      p.addLine(to: CGPoint(x: 20.02, y: 9.991))
      addAgentsPaperArc(&p, rx: 4.494, ry: 4.494, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 19.3435, y: 18.095))
      p.addLine(to: CGPoint(x: 19.3435, y: 12.418))
      addAgentsPaperArc(&p, rx: 0.79, ry: 0.79, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 18.9365, y: 11.751))
      p.closeSubpath()
      p.move(to: CGPoint(x: 20.948, y: 8.729))
      p.addLine(to: CGPoint(x: 20.806, y: 8.6438))
      p.addLine(to: CGPoint(x: 16.032, y: 5.8618))
      addAgentsPaperArc(&p, rx: 0.7759, ry: 0.776, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 15.2466, y: 5.8618))
      p.addLine(to: CGPoint(x: 9.409, y: 9.23))
      p.addLine(to: CGPoint(x: 9.409, y: 6.897))
      addAgentsPaperArc(&p, rx: 0.662, ry: 0.066, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 9.4374, y: 6.8355))
      p.addLine(to: CGPoint(x: 14.2674, y: 4.0485))
      addAgentsPaperArc(&p, rx: 4.499, ry: 4.499, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 20.9474, y: 8.7085))
      p.closeSubpath()
      p.move(to: CGPoint(x: 8.306, y: 12.863))
      p.addLine(to: CGPoint(x: 6.286, y: 11.699))
      addAgentsPaperArc(&p, rx: 0.804, ry: 0.08, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 6.248, y: 11.6423))
      p.addLine(to: CGPoint(x: 6.248, y: 6.074))
      addAgentsPaperArc(&p, rx: 4.499, ry: 4.499, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 13.624, y: 2.62))
      p.addLine(to: CGPoint(x: 13.482, y: 2.701))
      p.addLine(to: CGPoint(x: 8.704, y: 5.459))
      addAgentsPaperArc(&p, rx: 0.7948, ry: 0.795, rotation: 0, largeArc: false, sweep: false, to: CGPoint(x: 8.3113, y: 6.14))
      p.closeSubpath()
      p.move(to: CGPoint(x: 9.404, y: 10.498))
      p.addLine(to: CGPoint(x: 12.006, y: 8.998))
      p.addLine(to: CGPoint(x: 14.613, y: 10.498))
      p.addLine(to: CGPoint(x: 14.613, y: 13.497))
      p.addLine(to: CGPoint(x: 12.016, y: 14.997))
      p.addLine(to: CGPoint(x: 9.409, y: 13.497))
      p.closeSubpath()
    }

    private static let openCodePath = Path { p in
      p.move(to: CGPoint(x: 22, y: 24))
      p.addLine(to: CGPoint(x: 2, y: 24))
      p.addLine(to: CGPoint(x: 2, y: 0))
      p.addLine(to: CGPoint(x: 22, y: 0))
      p.closeSubpath()
      p.move(to: CGPoint(x: 17, y: 4.8))
      p.addLine(to: CGPoint(x: 7, y: 4.8))
      p.addLine(to: CGPoint(x: 7, y: 19.2))
      p.addLine(to: CGPoint(x: 17, y: 19.2))
      p.closeSubpath()
    }

    private static let githubCopilotPath = Path { p in
      p.move(to: CGPoint(x: 23.922, y: 16.997))
      p.addCurve(to: CGPoint(x: 12, y: 22.02), control1: CGPoint(x: 23.061, y: 18.492), control2: CGPoint(x: 18.063, y: 22.02))
      p.addCurve(to: CGPoint(x: 0.078, y: 16.997), control1: CGPoint(x: 5.937, y: 22.02), control2: CGPoint(x: 0.939, y: 18.492))
      addAgentsPaperArc(&p, rx: 0.641, ry: 0.641, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 0, y: 16.741))
      p.addLine(to: CGPoint(x: 0, y: 13.872))
      addAgentsPaperArc(&p, rx: 0.883, ry: 0.883, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 0.053, y: 13.652))
      p.addCurve(to: CGPoint(x: 2.658, y: 10.996), control1: CGPoint(x: 0.425, y: 12.717), control2: CGPoint(x: 1.4, y: 11.36))
      p.addCurve(to: CGPoint(x: 3.302, y: 9.479), control1: CGPoint(x: 2.825, y: 10.567), control2: CGPoint(x: 3.072, y: 9.941))
      addAgentsPaperArc(&p, rx: 10.098, ry: 10.098, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 3.25, y: 8.393))
      p.addCurve(to: CGPoint(x: 4.382, y: 5.025), control1: CGPoint(x: 3.25, y: 7.062), control2: CGPoint(x: 3.532, y: 5.894))
      p.addCurve(to: CGPoint(x: 5.856, y: 4.073), control1: CGPoint(x: 4.779, y: 4.619), control2: CGPoint(x: 5.272, y: 4.308))
      p.addCurve(to: CGPoint(x: 11.978, y: 1.98), control1: CGPoint(x: 7.255, y: 2.937), control2: CGPoint(x: 9.248, y: 1.98))
      p.addCurve(to: CGPoint(x: 18.144, y: 4.073), control1: CGPoint(x: 14.709, y: 1.98), control2: CGPoint(x: 16.745, y: 2.937))
      p.addCurve(to: CGPoint(x: 19.618, y: 5.025), control1: CGPoint(x: 18.728, y: 4.308), control2: CGPoint(x: 19.221, y: 4.619))
      p.addCurve(to: CGPoint(x: 20.75, y: 8.393), control1: CGPoint(x: 20.468, y: 5.894), control2: CGPoint(x: 20.75, y: 7.062))
      p.addCurve(to: CGPoint(x: 20.698, y: 9.479), control1: CGPoint(x: 20.75, y: 8.761), control2: CGPoint(x: 20.736, y: 9.126))
      p.addCurve(to: CGPoint(x: 21.342, y: 10.996), control1: CGPoint(x: 20.928, y: 9.941), control2: CGPoint(x: 21.175, y: 10.567))
      p.addCurve(to: CGPoint(x: 23.947, y: 13.652), control1: CGPoint(x: 22.6, y: 11.36), control2: CGPoint(x: 23.575, y: 12.717))
      addAgentsPaperArc(&p, rx: 0.841, ry: 0.841, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 24, y: 13.872))
      p.addLine(to: CGPoint(x: 24, y: 16.741))
      addAgentsPaperArc(&p, rx: 0.641, ry: 0.641, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 23.922, y: 16.997))
      p.closeSubpath()
      p.move(to: CGPoint(x: 12.172, y: 11.005))
      p.addLine(to: CGPoint(x: 11.828, y: 11.005))
      addAgentsPaperArc(&p, rx: 4.359, ry: 4.359, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 11.473, y: 11.513))
      p.addCurve(to: CGPoint(x: 7.965, y: 13.005), control1: CGPoint(x: 10.703, y: 12.46), control2: CGPoint(x: 9.555, y: 13.005))
      p.addCurve(to: CGPoint(x: 4.183, y: 11.746), control1: CGPoint(x: 6.24, y: 13.005), control2: CGPoint(x: 4.976, y: 12.646))
      addAgentsPaperArc(&p, rx: 2.137, ry: 2.137, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 4.098, y: 11.642))
      p.addLine(to: CGPoint(x: 4, y: 11.746))
      p.addLine(to: CGPoint(x: 4, y: 18.331))
      p.addCurve(to: CGPoint(x: 12, y: 20.51), control1: CGPoint(x: 5.435, y: 19.11), control2: CGPoint(x: 8.514, y: 20.51))
      p.addCurve(to: CGPoint(x: 20, y: 18.331), control1: CGPoint(x: 15.486, y: 20.51), control2: CGPoint(x: 18.565, y: 19.11))
      p.addLine(to: CGPoint(x: 20, y: 11.746))
      p.addLine(to: CGPoint(x: 19.902, y: 11.642))
      p.addCurve(to: CGPoint(x: 19.817, y: 11.746), control1: CGPoint(x: 19.902, y: 11.642), control2: CGPoint(x: 19.869, y: 11.687))
      p.addCurve(to: CGPoint(x: 16.035, y: 13.005), control1: CGPoint(x: 19.024, y: 12.646), control2: CGPoint(x: 17.76, y: 13.005))
      p.addCurve(to: CGPoint(x: 12.527, y: 11.513), control1: CGPoint(x: 14.445, y: 13.005), control2: CGPoint(x: 13.297, y: 12.46))
      addAgentsPaperArc(&p, rx: 4.359, ry: 4.359, rotation: 0, largeArc: false, sweep: true, to: CGPoint(x: 12.172, y: 11.005))
      p.closeSubpath()
      p.move(to: CGPoint(x: 14.5, y: 14.255))
      p.addCurve(to: CGPoint(x: 15.5, y: 15.255), control1: CGPoint(x: 15.049, y: 14.255), control2: CGPoint(x: 15.5, y: 14.706))
      p.addLine(to: CGPoint(x: 15.5, y: 17.255))
      p.addCurve(to: CGPoint(x: 14.5, y: 18.255), control1: CGPoint(x: 15.5, y: 17.804), control2: CGPoint(x: 15.049, y: 18.255))
      p.addCurve(to: CGPoint(x: 13.5, y: 17.255), control1: CGPoint(x: 13.951, y: 18.255), control2: CGPoint(x: 13.5, y: 17.804))
      p.addLine(to: CGPoint(x: 13.5, y: 15.255))
      p.addCurve(to: CGPoint(x: 14.5, y: 14.255), control1: CGPoint(x: 13.5, y: 14.706), control2: CGPoint(x: 13.951, y: 14.255))
      p.closeSubpath()
      p.move(to: CGPoint(x: 9.5, y: 14.255))
      p.addCurve(to: CGPoint(x: 10.5, y: 15.255), control1: CGPoint(x: 10.049, y: 14.255), control2: CGPoint(x: 10.5, y: 14.706))
      p.addLine(to: CGPoint(x: 10.5, y: 17.255))
      p.addCurve(to: CGPoint(x: 9.5, y: 18.255), control1: CGPoint(x: 10.5, y: 17.804), control2: CGPoint(x: 10.049, y: 18.255))
      p.addCurve(to: CGPoint(x: 8.5, y: 17.255), control1: CGPoint(x: 8.951, y: 18.255), control2: CGPoint(x: 8.5, y: 17.804))
      p.addLine(to: CGPoint(x: 8.5, y: 15.255))
      p.addCurve(to: CGPoint(x: 9.5, y: 14.255), control1: CGPoint(x: 8.5, y: 14.706), control2: CGPoint(x: 8.951, y: 14.255))
      p.closeSubpath()
      p.move(to: CGPoint(x: 12.813, y: 8.07))
      p.addCurve(to: CGPoint(x: 13.691, y: 10.567), control1: CGPoint(x: 12.949, y: 9.127), control2: CGPoint(x: 13.216, y: 9.983))
      p.addCurve(to: CGPoint(x: 16.035, y: 11.505), control1: CGPoint(x: 14.133, y: 11.111), control2: CGPoint(x: 14.825, y: 11.505))
      p.addCurve(to: CGPoint(x: 18.692, y: 10.754), control1: CGPoint(x: 17.608, y: 11.505), control2: CGPoint(x: 18.327, y: 11.168))
      p.addCurve(to: CGPoint(x: 19.25, y: 8.393), control1: CGPoint(x: 19.076, y: 10.319), control2: CGPoint(x: 19.25, y: 9.604))
      p.addCurve(to: CGPoint(x: 18.545, y: 6.074), control1: CGPoint(x: 19.25, y: 7.253), control2: CGPoint(x: 19.007, y: 6.546))
      p.addCurve(to: CGPoint(x: 15.721, y: 5.049), control1: CGPoint(x: 18.068, y: 5.586), control2: CGPoint(x: 17.226, y: 5.212))
      p.addCurve(to: CGPoint(x: 13.188, y: 5.578), control1: CGPoint(x: 14.234, y: 4.888), control2: CGPoint(x: 13.529, y: 5.187))
      p.addCurve(to: CGPoint(x: 12.75, y: 7.156), control1: CGPoint(x: 12.919, y: 5.885), control2: CGPoint(x: 12.751, y: 6.386))
      p.addLine(to: CGPoint(x: 12.75, y: 7.177))
      p.addCurve(to: CGPoint(x: 12.813, y: 8.07), control1: CGPoint(x: 12.75, y: 7.442), control2: CGPoint(x: 12.771, y: 7.739))
      p.closeSubpath()
      p.move(to: CGPoint(x: 11.187, y: 8.07))
      p.addCurve(to: CGPoint(x: 11.25, y: 7.176), control1: CGPoint(x: 11.229, y: 7.739), control2: CGPoint(x: 11.25, y: 7.442))
      p.addLine(to: CGPoint(x: 11.25, y: 7.156))
      p.addCurve(to: CGPoint(x: 10.812, y: 5.578), control1: CGPoint(x: 11.249, y: 6.386), control2: CGPoint(x: 11.081, y: 5.885))
      p.addCurve(to: CGPoint(x: 8.279, y: 5.049), control1: CGPoint(x: 10.471, y: 5.187), control2: CGPoint(x: 9.766, y: 4.888))
      p.addCurve(to: CGPoint(x: 5.455, y: 6.074), control1: CGPoint(x: 6.774, y: 5.212), control2: CGPoint(x: 5.932, y: 5.586))
      p.addCurve(to: CGPoint(x: 4.75, y: 8.393), control1: CGPoint(x: 4.993, y: 6.546), control2: CGPoint(x: 4.75, y: 7.253))
      p.addCurve(to: CGPoint(x: 5.308, y: 10.754), control1: CGPoint(x: 4.75, y: 9.604), control2: CGPoint(x: 4.925, y: 10.319))
      p.addCurve(to: CGPoint(x: 7.965, y: 11.505), control1: CGPoint(x: 5.673, y: 11.168), control2: CGPoint(x: 6.392, y: 11.505))
      p.addCurve(to: CGPoint(x: 10.309, y: 10.567), control1: CGPoint(x: 9.175, y: 11.505), control2: CGPoint(x: 9.867, y: 11.111))
      p.addCurve(to: CGPoint(x: 11.187, y: 8.07), control1: CGPoint(x: 10.784, y: 9.983), control2: CGPoint(x: 11.051, y: 9.127))
      p.closeSubpath()
    }

    private static let antigravityPath = Path { p in
      p.move(to: CGPoint(x: 21.751, y: 22.607))
      p.addCurve(to: CGPoint(x: 23.259, y: 21.099), control1: CGPoint(x: 23.091, y: 23.612), control2: CGPoint(x: 25.101, y: 22.942))
      p.addCurve(to: CGPoint(x: 12.037, y: 1), control1: CGPoint(x: 17.73, y: 15.74), control2: CGPoint(x: 18.904, y: 1))
      p.addCurve(to: CGPoint(x: 0.815, y: 21.1), control1: CGPoint(x: 5.17, y: 1), control2: CGPoint(x: 6.342, y: 15.74))
      p.addCurve(to: CGPoint(x: 2.322, y: 22.606), control1: CGPoint(x: -1.195, y: 23.109), control2: CGPoint(x: 0.982, y: 23.611))
      p.addCurve(to: CGPoint(x: 12.037, y: 12.892), control1: CGPoint(x: 7.514, y: 19.089), control2: CGPoint(x: 7.179, y: 12.892))
      p.addCurve(to: CGPoint(x: 21.751, y: 22.607), control1: CGPoint(x: 16.894, y: 12.892), control2: CGPoint(x: 16.559, y: 19.089))
      p.closeSubpath()
    }

    private static let otherCirclePath = Path { p in
      p.addEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))
    }

    private static let otherDotsPath = Path { p in
      p.addEllipse(in: CGRect(x: 6, y: 10.5, width: 3, height: 3))
      p.addEllipse(in: CGRect(x: 10.5, y: 10.5, width: 3, height: 3))
      p.addEllipse(in: CGRect(x: 15, y: 10.5, width: 3, height: 3))
    }
  }

  struct AgentSettingsSetupStep<Content: View>: View {
    let number: Int
    let title: String
    let content: Content
    @Environment(\.agentsConnectPalette) private var inheritedPalette
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var font
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ number: Int, title: String, @ViewBuilder content: () -> Content) {
      self.number = number
      self.title = title
      self.content = content()
    }

    var body: some View {
      let palette = inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
      HStack(alignment: .top, spacing: 12) {
        Text("\(number)")
          .font(font.font(size: scaled(11), weight: .semibold))
          .foregroundStyle(palette.primaryText)
          .frame(minWidth: 20, minHeight: 20)
          .background(Capsule().fill(palette.stepBadgeFill))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 8) {
          Text(title)
            .font(font.font(size: scaled(12), weight: .semibold))
            .foregroundStyle(palette.primaryText)
            .accessibilityAddTraits(.isHeader)
          content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private func scaled(_ size: CGFloat) -> CGFloat {
      SettingsPaperStyle.scaled(size, for: dynamicTypeSize)
    }
  }

  struct AgentSettingsPaperButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.agentsConnectPalette) private var inheritedPalette
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isHovered = false

    var height: CGFloat = 28
    var width: CGFloat = 0
    var primary = false

    static func colors(
      _ palette: AgentsConnectPalette, primary: Bool, destructive: Bool, pressed: Bool, hovered: Bool
    ) -> (ink: Color, fill: Color) {
      if primary || pressed { return (palette.primaryButtonText, palette.primaryButtonFill) }
      if destructive {
        let ink = FleckColorContrast.accessibleForeground(
          NSColor(palette.destructiveText), against: NSColor(palette.destructiveFill)
        )
        return (Color(nsColor: ink), palette.destructiveFill)
      }
      return (palette.primaryText, hovered ? palette.hoverFill : palette.buttonFill)
    }

    func makeBody(configuration: Configuration) -> some View {
      let palette = inheritedPalette ?? AgentsConnectPalette.resolve(theme: theme)
      let destructive = configuration.role == .destructive
      let shape = RoundedRectangle(cornerRadius: 6)
      let colors = Self.colors(
        palette, primary: primary, destructive: destructive, pressed: configuration.isPressed,
        hovered: isHovered
      )
      let border = primary
        ? palette.primaryButtonFill
        : destructive ? palette.destructiveBorder : palette.buttonBorder
      configuration.label
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: .medium))
        .foregroundStyle(colors.ink)
        .multilineTextAlignment(.center)
        .padding(.horizontal, destructive && width == 0 ? 12 : 10)
        .frame(minWidth: typeSize.isAccessibilitySize ? 0 : width, minHeight: height)
        .background(colors.fill, in: shape)
        .overlay {
          shape.strokeBorder(border, lineWidth: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(shape)
        .opacity(isEnabled ? (primary && configuration.isPressed ? 0.88 : 1) : 0.45)
        .onHover { isHovered = $0 }
    }
  }

  struct AgentPaperManualSetupButton: NSViewRepresentable {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fleckThemeSnapshot) private var theme
    let isExpanded: Bool
    let onActivate: () -> Void

    func makeNSView(context: Context) -> SetupButton {
      let view = SetupButton()
      view.title = "Manual setup"
      view.isBordered = false
      view.setButtonType(.momentaryPushIn)
      view.focusRingType = .none
      view.target = view
      view.action = #selector(SetupButton.activate)
      view.setAccessibilityElement(true)
      view.setAccessibilityRole(.button)
      view.setAccessibilityLabel(view.title)
      view.setAccessibilityIdentifier("settings-agents-cursor-manual-setup")
      return view
    }

    func updateNSView(_ view: SetupButton, context: Context) {
      let size = uiFont.pointSize(SettingsPaperStyle.scaled(12, for: typeSize))
      view.font = uiFont.fontName.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
      view.onActivate = onActivate
      view.increasedContrast = theme.increasedContrast
      view.setAccessibilityValue(isExpanded ? "Expanded" : "Collapsed")
      view.invalidateIntrinsicContentSize()
      view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SetupButton, context: Context) -> CGSize? {
      let size = nsView.intrinsicContentSize
      return CGSize(width: max(typeSize.isAccessibilitySize ? 0 : 132, size.width + 20),
        height: max(30, size.height + 8))
    }

    final class SetupButton: NSButton {
      var onActivate: (() -> Void)?
      var increasedContrast = false
      private var isTrackingPointer = false

      override var acceptsFirstResponder: Bool { isEnabled }
      override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

      override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
      }

      override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
      }

      override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
          event.keyCode == 49 || event.keyCode == 36
        else { return super.keyDown(with: event) }
        if !event.isARepeat { performClick(nil) }
      }

      override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isTrackingPointer = true
        highlight(true)
      }

      override func mouseDragged(with event: NSEvent) {
        if isTrackingPointer { highlight(bounds.contains(convert(event.locationInWindow, from: nil))) }
      }

      override func mouseUp(with event: NSEvent) {
        guard isTrackingPointer else { return }
        isTrackingPointer = false
        highlight(false)
        if isEnabled && bounds.contains(convert(event.locationInWindow, from: nil)) {
          sendAction(action, to: target)
        }
      }

      @objc func activate() { onActivate?() }

      override func draw(_ dirtyRect: NSRect) {
        let pressed = cell?.isHighlighted == true
        let focused = window?.firstResponder === self
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor(hex: pressed ? "#DEDEDC" : "#3A3A3A")!.setFill()
        shape.fill()
        NSColor(hex: focused || increasedContrast ? "#E6E6E6" : "#505050")!.setStroke()
        shape.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
          .font: font ?? NSFont.systemFont(ofSize: 12),
          .foregroundColor: NSColor(hex: pressed ? "#202020" : "#E6E6E6")!,
        ]
        let label = title as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
          withAttributes: attributes)
      }
    }
  }

  struct AgentSettingsPaperDisclosure: DisclosureGroupStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize

    var minHeight: CGFloat = 27
    var contentSpacing: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
      VStack(alignment: .leading, spacing: contentSpacing) {
        Button {
          configuration.isExpanded.toggle()
        } label: {
          HStack(spacing: 8) {
            Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 9, weight: .medium))
              .frame(width: 10)
              .accessibilityHidden(true)
            configuration.label
              .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)))
            Spacer(minLength: 0)
          }
          .foregroundStyle(SettingsPaperStyle.section(theme))
          .padding(.horizontal, 2)
          .padding(.vertical, 4)
          .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

        if configuration.isExpanded {
          configuration.content
        }
      }
    }
  }

  extension View {
    func agentDisclosureInsets(_ typeSize: DynamicTypeSize) -> some View {
      frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, typeSize.isAccessibilitySize ? 16 : 28)
    }

    @ViewBuilder
    func agentPaperDisclosure(_ enabled: Bool, useDefaultStyle: Bool = false) -> some View {
      if enabled {
        disclosureGroupStyle(AgentSettingsPaperDisclosure())
      } else if useDefaultStyle {
        self
      } else {
        disclosureGroupStyle(SettingsDisclosureGroupStyle())
      }
    }
  }

  enum AgentManualSetupFormat: Hashable {
    case json, command
  }

  enum AgentSetupCopy: Hashable {
    case configuration(UUID), terminal(AgentIntegrationKind)
    case terminalExample(AgentIntegrationKind)
    case configurationExample(AgentIntegrationKind)
    case exampleCommand, exampleArguments, exampleConfiguration
    case cursorConfiguration(UUID), visualStudioCodeConfiguration(UUID)
    case profileSnippet(UUID)
    case prompt(AgentIntegrationKind, UUID?, manual: Bool)

    var title: String {
      switch self {
      case .configuration: "Copy configuration"
      case .terminal: "Copy command"
      case .terminalExample, .exampleCommand: "Copy example"
      case .configurationExample: "Copy example"
      case .exampleArguments: "Copy example arguments"
      case .exampleConfiguration: "Copy example JSON"
      case .cursorConfiguration: "Copy Cursor JSON"
      case .visualStudioCodeConfiguration: "Copy VS Code JSON"
      case .profileSnippet: "Copy local setup"
      case .prompt: "Copy setup prompt"
      }
    }
  }

  struct AgentPaperSetupValues {
    private struct Stdio: Codable {
      let command: String
      let args: [String]
    }

    let command: String
    let arguments: [String]
    let serverName: String
    let configuration: String
    let openCodeConfiguration: String
    let antigravityConfiguration: String
    let githubCopilotConfiguration: String
    let profileID: UUID

    init?(setup: AgentClientSetup) {
      guard let stdio = try? JSONDecoder().decode(Stdio.self, from: Data(setup.genericConfiguration.utf8))
      else { return nil }
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let serverName = setup.connectionServerName
      guard let data = try? encoder.encode(["mcpServers": [serverName: stdio]]) else { return nil }
      self.command = stdio.command
      self.arguments = stdio.args
      self.serverName = serverName
      self.configuration = String(decoding: data, as: UTF8.self)
      self.openCodeConfiguration = setup.openCodeConfiguration
      self.antigravityConfiguration = setup.antigravityConfiguration
      self.githubCopilotConfiguration = setup.githubCopilotConfiguration
      self.profileID = setup.profileID
    }

    func configuration(for integration: AgentIntegrationKind) -> String? {
      switch integration {
      case .openCode:
        return openCodeConfiguration
      case .antigravity:
        return antigravityConfiguration
      case .githubCopilot:
        return githubCopilotConfiguration
      case .codex, .claudeCode, .kimi, .genericCLI:
        return nil
      }
    }

    func terminalCommand(for integration: AgentIntegrationKind) -> String? {
      let base: String
      switch integration {
      case .codex: base = "codex mcp add"
      case .claudeCode: base = AgentClientSetup.claudeCodeCommandPrefix
      case .openCode, .antigravity, .githubCopilot, .genericCLI, .kimi: return nil
      }
      return "\(base) \(ShellArgument.encode(serverName)) -- \(([command] + arguments).map(ShellArgument.encode).joined(separator: " "))"
    }

    static func exampleConfiguration(for integration: AgentIntegrationKind) -> String {
      switch integration {
      case .openCode:
        """
        {
          "mcp": {
            "servers": {
              "fleck-example": {
                "type": "local",
                "command": ["/path/to/fleck", "mcp", "--profile", "<profile-id>"]
              }
            }
          }
        }
        """
      case .antigravity:
        """
        {
          "mcpServers": {
            "fleck-example": {
              "command": "/path/to/fleck",
              "args": ["mcp", "--profile", "<profile-id>"]
            }
          }
        }
        """
      case .githubCopilot:
        """
        {
          "mcpServers": {
            "fleck-example": {
              "type": "local",
              "command": "/path/to/fleck",
              "args": ["mcp", "--profile", "<profile-id>"],
              "tools": ["*"]
            }
          }
        }
        """
      case .codex, .claudeCode, .kimi, .genericCLI:
        Self.exampleConfiguration
      }
    }

    static let exampleConfiguration = """
      {
        "mcpServers": {
          "fleck-example": {
            "command": "/path/to/fleck",
            "args": ["mcp", "--profile", "<profile-id>"]
          }
        }
      }
      """
  }
#endif
