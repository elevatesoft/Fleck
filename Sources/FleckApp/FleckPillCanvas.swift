#if os(macOS)
import SwiftUI
import QuartzCore

struct FleckPillCanvasLayers: Equatable {
  var rim = true
  var shoulders = false
  var signal = true
  var halo = true
}

enum FleckPillMaterial {
  static func usesLiquidGlass(reduceTransparency: Bool) -> Bool {
    if #available(macOS 26.0, *) { return !reduceTransparency }
    return false
  }
}

struct DictationPillShape: Shape, Equatable {
  let fill: FleckPillVectorPath
  let transform: CGAffineTransform

  static func live(expansion: Double) -> DictationPillShape {
    let shell = FleckPillGeometry.shell(expansion: expansion)
    return DictationPillShape(
      fill: shell.fill,
      transform: FleckPillPainter.glassViewMatrix(shell: shell.shellTransform)
    )
  }

  static func error(_ geometry: FleckErrorShellGeometry) -> DictationPillShape {
    DictationPillShape(fill: geometry.fill, transform: .identity)
  }

  func path(in rect: CGRect) -> Path {
    FleckPillPainter.glassPath(fill).applying(transform)
  }
}

#if DEBUG
enum FleckPillCanvasBackdrop: CaseIterable, Hashable {
  case clear
  case dark
  case bright

  var color: Color? {
    switch self {
    case .clear:
      nil
    case .dark:
      FleckPillPainter.color(0x07080B)
    case .bright:
      FleckPillPainter.color(0xF6F6F6)
    }
  }
}
#endif

private struct FleckProcessingSweep: NSViewRepresentable {
  let start: TimeInterval
  let color: Color
  let halo: Bool
  let glintY: CGFloat
  let yOffset: CGFloat

  final class Host: NSView {
    let beam = CAGradientLayer()
    var start: TimeInterval?
    var ink: NSColor?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Host {
    let host = Host()
    host.wantsLayer = true
    let beam = host.beam
    beam.type = .radial
    beam.startPoint = CGPoint(x: 0.5, y: 0.5)
    beam.endPoint = CGPoint(x: 1, y: 1)
    beam.locations = [0, 1.0 / 3, 2.0 / 3, 1].map { NSNumber(value: $0) }
    let scale = FleckPillGeometry.artworkScale
    let sigma = FleckPillMotion.processingGlintRailGeometry(progress: 0).sigma
    let rail = Self.railSpan
    beam.bounds.size = CGSize(width: 6 * sigma * scale, height: 4.8 * scale)
    beam.position = CGPoint(
      x: (rail.start + rail.end) / 2, y: (12 + glintY) * scale + yOffset
    )
    beam.shadowRadius = 1.2 * scale
    beam.shadowOffset = .zero
    host.layer?.addSublayer(beam)
    return host
  }

  private static var railSpan: (start: CGFloat, end: CGFloat) {
    let scale = FleckPillGeometry.artworkScale
    let start = FleckPillMotion.processingGlintRailGeometry(progress: 0).centerX
    let end = FleckPillMotion.processingGlintRailGeometry(progress: 1).centerX
    return (CGFloat(scale * (8 + start)), CGFloat(scale * (8 + end)))
  }

  func updateNSView(_ host: Host, context: Context) {
    let beam = host.beam
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let ink = NSColor(color)
    beam.position.y = (12 + glintY) * FleckPillGeometry.artworkScale + yOffset
    if host.ink != ink {
      host.ink = ink
      beam.colors = [0.98, 0.58, 0.13, 0].map { ink.withAlphaComponent($0).cgColor }
      beam.shadowColor = ink.cgColor
    }
    beam.shadowOpacity = halo ? 0.4 : 0
    guard host.start != start else { return }
    host.start = start
    let travel = CABasicAnimation(keyPath: "transform.translation.x")
    let rail = Self.railSpan
    let halfWidth = (rail.end - rail.start) / 2
    travel.fromValue = -halfWidth
    travel.toValue = halfWidth
    travel.fillMode = .forwards
    let fade = CAKeyframeAnimation(keyPath: "opacity")
    let sweep = FleckPillMotion.liveGlintPeriod / FleckPillMotion.liveGlintCycle
    let edge = FleckPillMotion.liveGlintFade * sweep
    fade.keyTimes = [0, edge, sweep - edge, sweep, 1].map { NSNumber(value: $0) }
    fade.values = [0, 1, 1, 0, 0]
    fade.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1), count: 4)
    let cycle = CAAnimationGroup()
    cycle.duration = FleckPillMotion.liveGlintCycle
    travel.duration = FleckPillMotion.liveGlintPeriod
    fade.duration = cycle.duration
    cycle.animations = [travel, fade]
    cycle.repeatCount = .infinity
    cycle.beginTime = beam.convertTime(CACurrentMediaTime(), from: nil) - max(0, ProcessInfo.processInfo.systemUptime - start)
    beam.add(cycle, forKey: "sweep")
  }
}

struct FleckPillCanvas: View {
  var frame: FleckPillArtworkFrame
  var layers = FleckPillCanvasLayers()
  var colors = FleckRailColors()
  var renderGeneration: UInt64 = 0
  var renderSessionID: UUID?
  var receipt: FleckPillRenderReceipt?
  var sweepStart: TimeInterval?
  var scale: CGFloat = 1

  #if DEBUG
  var backdrop: FleckPillCanvasBackdrop = .clear
  #endif

  init(
    frame: FleckPillArtworkFrame,
    layers: FleckPillCanvasLayers = FleckPillCanvasLayers(),
    renderGeneration: UInt64 = 0,
    renderSessionID: UUID? = nil,
    receipt: FleckPillRenderReceipt? = nil,
    sweepStart: TimeInterval? = nil,
    scale: CGFloat = 1,
    colors: FleckRailColors = FleckRailColors()
  ) {
    self.frame = frame
    self.layers = layers
    self.renderGeneration = renderGeneration
    self.renderSessionID = renderSessionID
    self.receipt = receipt
    self.sweepStart = sweepStart
    self.scale = scale
    self.colors = colors
  }

  #if DEBUG
  init(
    frame: FleckPillMotionFrame,
    layers: FleckPillCanvasLayers = FleckPillCanvasLayers(),
    backdrop: FleckPillCanvasBackdrop = .clear,
    colors: FleckRailColors = FleckRailColors()
  ) {
    self.frame = frame.artworkFrame
    self.layers = layers
    self.renderGeneration = 0
    self.renderSessionID = nil
    self.receipt = nil
    self.backdrop = backdrop
    self.colors = colors
  }

  init(
    frame: FleckPillArtworkFrame,
    layers: FleckPillCanvasLayers = FleckPillCanvasLayers(),
    backdrop: FleckPillCanvasBackdrop
  ) {
    self.frame = frame
    self.layers = layers
    self.renderGeneration = 0
    self.renderSessionID = nil
    self.receipt = nil
    self.backdrop = backdrop
  }

  private var backdropColor: Color? { backdrop.color }
  #else
  private var backdropColor: Color? { nil }
  #endif

  var body: some View {
    ZStack {
      Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, size in
        if let color = backdropColor {
          context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
        }
        var artwork = frame
        if sweepStart != nil { artwork.glintOpacity = 0 }
        #if DEBUG
        let drawStart = CACurrentMediaTime()
        #endif
        var scaled = context
        scaled.scaleBy(x: scale, y: scale)
        FleckPillPainter.draw(artwork, layers: layers, colors: colors, in: scaled)
        receipt?.record(artwork, generation: renderGeneration, sessionID: renderSessionID)
        #if DEBUG
        FleckPillFrameLog.shared?.draw(start: drawStart, end: CACurrentMediaTime(), generation: renderGeneration)
        #endif
      }
      if let sweepStart {
        FleckProcessingSweep(
          start: sweepStart, color: colors.pillSignalColor, halo: layers.halo,
          glintY: colors.paperProcessingGlintY, yOffset: colors.paperPillYOffset
        )
          .frame(width: FleckPillGeometry.canvasSize.width, height: FleckPillGeometry.canvasSize.height)
          .scaleEffect(scale)
          .allowsHitTesting(false)
      }
    }
    .frame(
      width: FleckPillGeometry.canvasSize.width * scale,
      height: FleckPillGeometry.canvasSize.height * scale
    )
    .accessibilityHidden(true)
  }
}

struct FleckErrorCanvas: View {
  let presentation: FleckErrorPresentation
  let frame: FleckPillArtworkFrame
  let sourceFrame: FleckPillArtworkFrame?
  let increaseContrast: Bool
  let reduceTransparency: Bool
  let colors: FleckRailColors
  var geometry: FleckErrorShellGeometry? = nil
  var liveOpacity: Double = 1

  private var layout: FleckErrorLayout { presentation.layout }

  static func contentClip(_ geometry: FleckErrorShellGeometry) -> Path {
    FleckPillPainter.path(geometry.fill)
  }

  var body: some View {
    ZStack {
      shellCanvas
    }
    .frame(width: presentation.canvasSize.width, height: presentation.canvasSize.height)
    .accessibilityHidden(true)
  }

  private var shellCanvas: some View {
    Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { canvasContext, _ in
      #if DEBUG
      let drawStart = CACurrentMediaTime()
      defer {
        FleckPillFrameLog.shared?.drawError(start: drawStart, end: CACurrentMediaTime(), progress: presentation.dismissal)
      }
      #endif
      var context = canvasContext
      context.translateBy(
        x: (presentation.canvasSize.width - layout.canvasWidth) / 2,
        y: presentation.canvasSize.height - layout.canvasHeight
      )
      let normalFrame = sourceFrame ?? frame
      let normalOffset = CGPoint(
        x: (layout.canvasWidth - FleckPillGeometry.canvasSize.width) / 2,
        y: layout.canvasHeight - FleckPillGeometry.canvasSize.height
      )
      let halo = !reduceTransparency && !increaseContrast
      let reducedSample = presentation.reducedSample
      if presentation.fadeOnly, reducedSample.showsDestination {
        context.opacity = reducedSample.opacity * liveOpacity
        context.translateBy(x: normalOffset.x, y: normalOffset.y)
        FleckPillPainter.draw(
          presentation.reducedOutgoingFrame ?? normalFrame,
          layers: FleckPillCanvasLayers(rim: true, signal: true, halo: halo),
          colors: colors,
          in: context
        )
        return
      }

      let geometry = self.geometry ?? presentation.shell(
        liveExpansion: presentation.target == .activating ? frame.expansion : nil
      )
      if presentation.fadeOnly { context.opacity = reducedSample.opacity }
      let normalMix = presentation.fadeOnly ? 0 : presentation.dismissal
      let baselineOffset = layout.canvasHeight - layout.baseline + colors.paperPillYOffset
      context.translateBy(x: 0, y: baselineOffset * normalMix)
      FleckPillPainter.drawError(
        geometry,
        layout: layout,
        increaseContrast: increaseContrast,
        colors: colors,
        isMorphing: presentation.origin != nil,
        normalMix: normalMix,
        in: context
      )
      let retainedSignal = presentation.retainedSignalFrame
      let drawsLiveSignal = !presentation.fadeOnly && normalFrame.signalOpacity > 0
        && presentation.signalOpacity > 0
      if retainedSignal != nil || drawsLiveSignal {
        context.clip(to: Self.contentClip(geometry))
        context.translateBy(x: normalOffset.x, y: normalOffset.y - baselineOffset * normalMix)
        if let retainedSignal {
          FleckPillPainter.drawLiveSignal(retainedSignal, haloVisible: halo, colors: colors, in: context)
        }
        if drawsLiveSignal {
          var signal = normalFrame
          signal.signalOpacity *= presentation.signalOpacity
          FleckPillPainter.drawLiveSignal(signal, haloVisible: halo, colors: colors, in: context)
        }
      }
    }
    .frame(width: presentation.canvasSize.width, height: presentation.canvasSize.height)
    .accessibilityHidden(true)
  }
}

struct FleckErrorButtonCanvas: View {
  let feedback: FleckErrorButtonFeedback
  let increaseContrast: Bool
  let reduceMotion: Bool

  var body: some View {
    ZStack {
      FleckErrorButtonStopsCanvas(
        stops: feedback.stops,
        increaseContrast: increaseContrast
      )
        .animation(animation(duration: FleckErrorGeometry.buttonFillRimDuration), value: feedback.stops)
      if !increaseContrast {
        FleckErrorButtonReflectionCanvas(opacity: feedback.reflection)
          .animation(
            animation(duration: FleckErrorGeometry.buttonColorReflectionDuration),
            value: feedback.reflection
          )
      }
    }
    .frame(
      width: FleckErrorLayout.approved.buttonFaceWidth,
      height: FleckErrorLayout.approved.buttonFaceHeight
    )
    .accessibilityHidden(true)
  }

  private func animation(duration: Double) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: duration)
  }
}

private typealias FleckErrorButtonStopPair = AnimatablePair<Double, Double>
private typealias FleckErrorButtonStopQuad = AnimatablePair<FleckErrorButtonStopPair, FleckErrorButtonStopPair>
private typealias FleckErrorButtonStopVector = AnimatablePair<FleckErrorButtonStopQuad, FleckErrorButtonStopPair>

private struct FleckErrorButtonStopsCanvas: View, Animatable {
  var stops: FleckErrorButtonStops
  let increaseContrast: Bool

  nonisolated var animatableData: FleckErrorButtonStopVector {
    get {
      AnimatablePair(
        AnimatablePair(
          AnimatablePair(stops.fill[0], stops.fill[1]),
          AnimatablePair(stops.fill[2], stops.rim[0])
        ),
        AnimatablePair(stops.rim[1], stops.rim[2])
      )
    }
    set {
      stops = FleckErrorButtonStops(
        fill: [newValue.first.first.first, newValue.first.first.second, newValue.first.second.first],
        rim: [newValue.first.second.second, newValue.second.first, newValue.second.second]
      )
    }
  }

  var body: some View {
    Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, _ in
      FleckPillPainter.drawErrorButtonStops(
        stops,
        increaseContrast: increaseContrast,
        in: context
      )
    }
    .frame(
      width: FleckErrorLayout.approved.buttonFaceWidth,
      height: FleckErrorLayout.approved.buttonFaceHeight
    )
    .accessibilityHidden(true)
  }
}

private struct FleckErrorButtonReflectionCanvas: View, Animatable {
  var opacity: Double

  nonisolated var animatableData: Double {
    get { opacity }
    set { opacity = newValue }
  }

  var body: some View {
    Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, _ in
      FleckPillPainter.drawErrorButtonReflection(opacity, in: context)
    }
    .frame(
      width: FleckErrorLayout.approved.buttonFaceWidth,
      height: FleckErrorLayout.approved.buttonFaceHeight
    )
    .accessibilityHidden(true)
  }
}

private enum FleckPillPainter {
  private static let insideRim = [
    (0.0, color(0xAFB3BD, alpha: 0.24)),
    (0.22, color(0xA0A5B0, alpha: 0.14)),
    (0.8, color(0x949BA8, alpha: 0.07)),
    (1.0, color(0x8A919E, alpha: 0)),
  ]
  private static let shoulderLeft = [
    (0.0, color(0xFFFFFF, alpha: 0.82)),
    (0.23, color(0xE0E2E9, alpha: 0.47)),
    (0.6, color(0x9B9FA9, alpha: 0.19)),
    (1.0, color(0x797D87, alpha: 0)),
  ]
  private static let shoulderRight = [
    (0.0, color(0xFFFFFF, alpha: 0.66)),
    (0.24, color(0xE0E2E9, alpha: 0.39)),
    (0.65, color(0x9B9FA9, alpha: 0.15)),
    (1.0, color(0x797D87, alpha: 0)),
  ]
  fileprivate static func color(_ rgb: UInt32, alpha: Double = 1) -> Color {
    Color(
      .sRGB,
      red: Double((rgb >> 16) & 0xFF) / 255,
      green: Double((rgb >> 8) & 0xFF) / 255,
      blue: Double(rgb & 0xFF) / 255,
      opacity: alpha
    )
  }

  static func draw(
    _ frame: FleckPillArtworkFrame,
    layers: FleckPillCanvasLayers,
    colors: FleckRailColors = FleckRailColors(),
    in context: GraphicsContext
  ) {
    let shell = FleckPillGeometry.shell(expansion: frame.expansion)
    let yOffset = colors.paperPillYOffset
    let shellMatrix = viewMatrix(shell: shell.shellTransform, yOffset: yOffset)
    let shellFill = path(shell.fill).applying(shellMatrix)
    context.fill(shellFill, with: .color(colors.pillBezelColor))
    #if DEBUG
    if layers.shoulders {
      var reference = context
      reference.clip(to: shellFill)
      reference.opacity = shell.expansion
      drawActiveLight(
        in: reference,
        matrix: viewMatrix(shell: shell.shellTransform, light: shell.lightTransform, yOffset: yOffset)
      )
    }
    #endif
    if layers.rim {
      drawBezelEdge(
        path(shell.contour).applying(shellMatrix),
        top: point(0, shell.bodyTop, transform: shellMatrix).y,
        baseline: point(0, FleckPillGeometry.baseline, transform: shellMatrix).y,
        light: colors.pillBezelIsLight,
        increaseContrast: colors.increasedContrast,
        paperEdge: true,
        in: context
      )
    }
    if layers.signal, frame.signalOpacity > 0, shell.expansion > 0 {
      drawLiveSignal(frame, shell: shell, haloVisible: layers.halo, colors: colors, in: context)
    }
  }

  static func drawLiveSignal(
    _ frame: FleckPillArtworkFrame,
    shell: FleckPillShellGeometry? = nil,
    haloVisible: Bool,
    colors: FleckRailColors,
    in context: GraphicsContext
  ) {
    let shell = shell ?? FleckPillGeometry.shell(expansion: frame.expansion)
    let yOffset = colors.paperPillYOffset
    drawSignal(
      frame,
      geometry: FleckPillMotion.signalGeometry(frame),
      in: context,
      clip: path(shell.fill).applying(viewMatrix(yOffset: yOffset)),
      matrix: viewMatrix(light: shell.lightTransform, yOffset: yOffset),
      haloVisible: haloVisible,
      colors: colors,
      ink: colors.pillSignalColor
    )
  }

  static func drawError(
    _ geometry: FleckErrorShellGeometry,
    layout: FleckErrorLayout,
    increaseContrast: Bool,
    colors: FleckRailColors,
    isMorphing: Bool,
    normalMix: Double,
    in context: GraphicsContext
  ) {
    let contour = path(geometry.contour)
    context.fill(path(geometry.fill), with: .color(colors.errorBezelColor))
    if layout.usesPaperV6 || normalMix > 0 {
      drawBezelEdge(
        contour,
        top: CGFloat(geometry.baseline - geometry.height),
        baseline: CGFloat(geometry.baseline),
        light: colors.errorShellIsLight,
        increaseContrast: increaseContrast,
        paperEdge: true,
        midStop: FleckPillGeometry.mix(41.0 / 75.0, 0.55, normalMix),
        in: context
      )
    } else if !colors.errorShellIsLight, !colors.usesLiquidGlass, !increaseContrast {
      let fullRim = 1 - geometry.dismissal
      let left = (layout.isRouting ? 38.928 : 29.716) * fullRim
      let right = (layout.isRouting ? 41.942 : 29.716) * fullRim
      var rim = context
      var clip = CGRect(
        x: left - 0.5, y: 0, width: layout.canvasWidth - left - right + 1, height: layout.canvasHeight
      )
      if isMorphing {
        let overhang = max(0, (geometry.width - layout.visibleWidth) / 2)
        let rise = max(0, geometry.height + 1 - geometry.baseline)
        clip = CGRect(
          x: clip.minX - overhang, y: -rise,
          width: clip.width + 2 * overhang, height: clip.height + rise
        )
      }
      rim.clip(to: Path(clip))
      rim.stroke(
        contour,
        with: .color(color(0x29292B)),
        style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
      )
    } else {
      drawBezelEdge(
        contour,
        top: CGFloat(layout.topInset),
        baseline: CGFloat(layout.baseline),
        light: colors.errorShellIsLight,
        increaseContrast: increaseContrast,
        in: context
      )
    }
  }

  static func drawErrorRepairProgress(
    _ sample: FleckErrorRepairSample,
    increaseContrast: Bool,
    reduceTransparency: Bool,
    colors: FleckRailColors,
    layout: FleckErrorLayout,
    centerX: Double? = nil,
    in context: GraphicsContext
  ) {
    let frame = FleckPillArtworkFrame(
      expansion: 1,
      energy: 0,
      phase: 0,
      activationMix: 0,
      processingMix: 1,
      signalOpacity: 1,
      glint: sample.glint,
      glintOpacity: sample.opacity
    )
    let shell = FleckErrorGeometry.shell(layout: layout)
    let shellTransform = CGAffineTransform(
      a: layout.scale,
      b: 0,
      c: 0,
      d: layout.scale * layout.verticalFactor,
      tx: layout.artworkPadding,
      ty: layout.topInset
    )
    drawSignal(
      frame,
      geometry: FleckPillMotion.signalGeometry(frame),
      in: context,
      clip: path(shell.artworkFill).applying(shellTransform),
      matrix: FleckErrorGeometry.repairProgressTransform(layout: layout, centerX: centerX),
      haloVisible: !reduceTransparency && !increaseContrast,
      colors: colors,
      ink: colors.errorSignalColor,
      usesPaperGlint: false
    )
  }

  static func drawErrorButtonStops(
    _ stops: FleckErrorButtonStops,
    increaseContrast: Bool,
    in context: GraphicsContext
  ) {
    let width = FleckErrorLayout.approved.buttonFaceWidth
    let height = FleckErrorLayout.approved.buttonFaceHeight
    let rect = CGRect(x: 0.5, y: 0.5, width: width - 1, height: height - 1)
    let face = Path(roundedRect: rect, cornerSize: CGSize(width: rect.height / 2, height: rect.height / 2))
    if increaseContrast {
      context.fill(face, with: .color(Color(nsColor: .controlBackgroundColor)))
      context.stroke(face, with: .color(Color(nsColor: .controlTextColor)), lineWidth: 1)
      return
    }
    context.fill(
      face,
      with: .color(Color(.sRGB, red: stops.fill[0], green: stops.fill[1], blue: stops.fill[2]))
    )
    context.stroke(
      face,
      with: .color(Color(.sRGB, red: stops.rim[0], green: stops.rim[1], blue: stops.rim[2])),
      lineWidth: 1
    )
  }

  static func drawErrorButtonReflection(_ opacity: Double, in context: GraphicsContext) {
    let width = FleckErrorLayout.approved.buttonFaceWidth
    let height = FleckErrorLayout.approved.buttonFaceHeight
    let rect = CGRect(x: 0.8, y: 0.8, width: width - 1.6, height: height - 1.6)
    let reflection = Path(roundedRect: rect, cornerSize: CGSize(width: 10.2, height: 10.2))
    context.drawLayer { glass in
      glass.opacity = opacity
      fillRadial(
        in: glass,
        shape: reflection,
        transform: radialMatrix(
          center: point(20, 0.7),
          radiusX: 38,
          radiusY: 14,
          angle: 0,
          outer: .identity
        ),
        stops: [
          (0.0, color(0xFFFFFF)),
          (0.5, color(0xFFFFFF, alpha: 0.38)),
          (1.0, color(0xFFFFFF, alpha: 0)),
        ]
      )
    }
  }

  private static func drawErrorActiveLight(
    in context: GraphicsContext,
    transform: CGAffineTransform,
    extra: Double,
    visible: Bool
  ) {
    let poolCenter = 112 + extra / 2
    let poolRadius = 73 + extra / 2
    let pool = ellipse(poolCenter, 24, poolRadius, 20).applying(transform)
    fillRadial(
      in: context,
      shape: pool,
      transform: radialMatrix(
        center: point(poolCenter, 20),
        radiusX: poolRadius,
        radiusY: 20,
        angle: 0,
        outer: transform
      ),
      stops: [
        (0.0, color(0xAAAEBA, alpha: 0.06)),
        (1.0, color(0xAAAEBA, alpha: 0)),
      ]
    )
    guard visible else { return }
    let shoulderLeft = path("M 29 39 C 41 36 43.3 24 51 14 C 57.8 5.2 65 4.4 82 3.8")
    let shoulderRight = widenedPath(
      path("M 195 39 C 183 36 180.7 24 173 14 C 166.2 5.2 159 4.4 142 3.8"),
      extra: extra
    )
    var shouldersPath = shoulderLeft
    shouldersPath.addPath(shoulderRight)
    drawBlurred(in: context, transform: transform, radius: 3.2, opacity: 1) { glow in
      fillLinearStroke(
        glow,
        path: shouldersPath,
        width: 4.6,
        transform: .identity,
        stops: insideRim,
        start: point(0, 0),
        end: point(0, 40)
      )
    }
    drawBlurred(in: context, transform: transform, radius: 0.7, opacity: 1) { glow in
      fillLinearStroke(
        glow,
        path: shouldersPath,
        width: 1.5,
        transform: .identity,
        stops: insideRim,
        start: point(0, 0),
        end: point(0, 40)
      )
    }
    let blackEdge = widenedPath(
      path("M 45 23 C 52 9 63 3.2 79 3.4 L 145 3.4 C 161 3.2 172 9 179 23"),
      extra: extra
    )
    drawBlurred(in: context, transform: transform, radius: 0.7, opacity: 0.7) { edge in
      edge.fill(stroked(blackEdge, width: 1.4), with: .color(color(0x050506)))
    }
    for (line, stops, centerX, angle) in [
      (shoulderLeft, shoulderLeftStops, 53.0, -41.0),
      (shoulderRight, shoulderRightStops, 171.0 + extra, 41.0),
    ] {
      let centerY = 12.0
      let ellipseShape = ellipse(
        centerX + (centerX < 100 ? 2 : -2), 13, 27, 26
      ).applying(transform)
      context.drawLayer { glow in
        glow.opacity = 0.26
        fillRadial(
          in: glow,
          shape: ellipseShape,
          transform: radialMatrix(
            center: point(centerX, centerY),
            radiusX: 20,
            radiusY: 10,
            angle: angle,
            outer: transform
          ),
          stops: stops
        )
      }
      drawBlurred(in: context, transform: transform, radius: 1.6, opacity: 1) { soft in
        fillRadial(
          in: soft,
          shape: stroked(line, width: 8),
          transform: radialMatrix(
            center: point(centerX, centerY), radiusX: 20, radiusY: 10,
            angle: angle, outer: .identity
          ),
          stops: stops
        )
      }
      drawBlurred(in: context, transform: transform, radius: 0.7, opacity: 1) { near in
        fillRadial(
          in: near,
          shape: stroked(line, width: 3.6),
          transform: radialMatrix(
            center: point(centerX, centerY), radiusX: 20, radiusY: 10,
            angle: angle, outer: .identity
          ),
          stops: stops
        )
      }
      let fine = centerX < 100
        ? path("M 46 22 C 51 13 55.5 8.6 63.5 5.9")
        : widenedPath(path("M 178 22 C 173 13 168.5 8.6 160.5 5.9"), extra: extra)
      drawBlurred(in: context, transform: transform, radius: 0.7, opacity: 1) { highlight in
        fillRadial(
          in: highlight,
          shape: stroked(fine, width: centerX < 100 ? 1.2 : 1.15),
          transform: radialMatrix(
            center: point(centerX, centerY), radiusX: 20, radiusY: 10,
            angle: angle, outer: .identity
          ),
          stops: stops
        )
      }
    }
  }

  private static let shoulderLeftStops = [
    (0.0, color(0xFFFFFF, alpha: 0.82)),
    (0.23, color(0xE0E2E9, alpha: 0.47)),
    (0.6, color(0x9B9FA9, alpha: 0.19)),
    (1.0, color(0x797D87, alpha: 0)),
  ]
  private static let shoulderRightStops = [
    (0.0, color(0xFFFFFF, alpha: 0.66)),
    (0.24, color(0xE0E2E9, alpha: 0.39)),
    (0.65, color(0x9B9FA9, alpha: 0.15)),
    (1.0, color(0x797D87, alpha: 0)),
  ]

  private static func widenedPath(_ path: Path, extra: Double) -> Path {
    func adjust(_ point: CGPoint) -> CGPoint {
      CGPoint(x: point.x > 112 ? point.x + extra : point.x, y: point.y)
    }
    let result = CGMutablePath()
    path.cgPath.applyWithBlock { pointer in
      let element = pointer.pointee
      switch element.type {
      case .moveToPoint:
        result.move(to: adjust(element.points[0]))
      case .addLineToPoint:
        result.addLine(to: adjust(element.points[0]))
      case .addQuadCurveToPoint:
        result.addQuadCurve(
          to: adjust(element.points[1]),
          control: adjust(element.points[0])
        )
      case .addCurveToPoint:
        result.addCurve(
          to: adjust(element.points[2]),
          control1: adjust(element.points[0]),
          control2: adjust(element.points[1])
        )
      case .closeSubpath:
        result.closeSubpath()
      @unknown default:
        break
      }
    }
    return Path(result)
  }

  #if DEBUG
  private static func drawActiveLight(
    in context: GraphicsContext,
    matrix: CGAffineTransform
  ) {
    let pool = ellipse(112, 24, 73, 20).applying(matrix)
    fillRadial(
      in: context,
      shape: pool,
      transform: radialMatrix(center: point(112, 20), radiusX: 73, radiusY: 20, angle: 0, outer: matrix),
      stops: [
        (0.0, color(0xAAAEBA, alpha: 0.125)),
        (1.0, color(0xAAAEBA, alpha: 0)),
      ]
    )
    let shoulderL = path("M 29 39 C 41 36 43.3 24 51 14 C 57.8 5.2 65 4.4 82 3.8")
    let shoulderR = path("M 195 39 C 183 36 180.7 24 173 14 C 166.2 5.2 159 4.4 142 3.8")
    let shoulderPairs = [(shoulderL, shoulderLeft, 53.0, -41.0, 0.82), (shoulderR, shoulderRight, 171.0, 41.0, 0.66)]
    var shoulderPairPath = shoulderL
    shoulderPairPath.addPath(shoulderR)
    drawBlurred(in: context, transform: matrix, radius: 3.2, opacity: 1) { glow in
      fillLinearStroke(
        glow,
        path: shoulderPairPath,
        width: 4.6,
        transform: .identity,
        stops: insideRim,
        start: point(0, 0),
        end: point(0, 40)
      )
    }
    drawBlurred(in: context, transform: matrix, radius: 0.7, opacity: 1) { glow in
      fillLinearStroke(
        glow,
        path: shoulderPairPath,
        width: 1.5,
        transform: .identity,
        stops: insideRim,
        start: point(0, 0),
        end: point(0, 40)
      )
    }
    let blackEdge = path("M 45 23 C 52 9 63 3.2 79 3.4 L 145 3.4 C 161 3.2 172 9 179 23")
    drawBlurred(in: context, transform: matrix, radius: 0.7, opacity: 0.7) { edge in
      edge.fill(stroked(blackEdge, width: 1.4), with: .color(color(0x050506)))
    }
    for (line, stops, centerX, angle, _) in shoulderPairs {
      let centerY = 12.0
      let ellipseShape = ellipse(centerX + (centerX < 100 ? 2 : -2), 13, 27, 26).applying(matrix)
      context.drawLayer { glow in
        glow.opacity = 0.26
        fillRadial(
          in: glow,
          shape: ellipseShape,
          transform: radialMatrix(center: point(centerX, centerY), radiusX: 20, radiusY: 10, angle: angle, outer: matrix),
          stops: stops
        )
      }
      drawBlurred(in: context, transform: matrix, radius: 1.6, opacity: 1) { soft in
        fillRadial(
          in: soft,
          shape: stroked(line, width: 8),
          transform: radialMatrix(center: point(centerX, centerY), radiusX: 20, radiusY: 10, angle: angle, outer: .identity),
          stops: stops
        )
      }
      drawBlurred(in: context, transform: matrix, radius: 0.7, opacity: 1) { near in
        fillRadial(
          in: near,
          shape: stroked(line, width: 3.6),
          transform: radialMatrix(center: point(centerX, centerY), radiusX: 20, radiusY: 10, angle: angle, outer: .identity),
          stops: stops
        )
      }
      let fine = centerX < 100
        ? path("M 46 22 C 51 13 55.5 8.6 63.5 5.9")
        : path("M 178 22 C 173 13 168.5 8.6 160.5 5.9")
      drawBlurred(in: context, transform: matrix, radius: 0.7, opacity: 1) { highlight in
        fillRadial(
          in: highlight,
          shape: stroked(fine, width: centerX < 100 ? 1.2 : 1.15),
          transform: radialMatrix(center: point(centerX, centerY), radiusX: 20, radiusY: 10, angle: angle, outer: .identity),
          stops: stops
        )
      }
    }
  }
  #endif

  private static func clippedAboveBaseline(
    _ context: GraphicsContext,
    baseline: Double,
    inset: Double
  ) -> GraphicsContext {
    var clipped = context
    clipped.clip(
      to: Path(CGRect(x: -2048, y: -2048, width: 4096, height: 2048 + baseline - inset))
    )
    return clipped
  }

  private static func drawBezelEdge(
    _ contour: Path,
    top: CGFloat,
    baseline: CGFloat,
    light: Bool,
    increaseContrast: Bool,
    paperEdge: Bool = false,
    midStop: Double = 0.55,
    in context: GraphicsContext
  ) {
    let ink = light ? 0x000000 : 0xFFFFFF
    let alpha = increaseContrast ? 0.5 : (light ? 0.11 : 0.13)
    let middle = paperEdge ? (increaseContrast ? 0.3 : (light ? 0.067 : 0.08)) : alpha * 0.6
    let width: CGFloat = increaseContrast ? 1 : 0.5
    let clipped = clippedAboveBaseline(context, baseline: baseline, inset: 0.2)
    clipped.stroke(
      contour,
      with: linear(
        [(0, color(UInt32(ink), alpha: alpha)), (midStop, color(UInt32(ink), alpha: middle)), (1, color(UInt32(ink), alpha: 0))],
        start: CGPoint(x: 0, y: top),
        end: CGPoint(x: 0, y: baseline)
      ),
      style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    )
  }

  private static func drawSignal(
    _ frame: FleckPillArtworkFrame,
    geometry: FleckPillSignalGeometry,
    in context: GraphicsContext,
    clip: Path,
    matrix: CGAffineTransform,
    haloVisible: Bool,
    colors: FleckRailColors,
    ink signalColor: Color,
    usesPaperGlint: Bool = true
  ) {
    context.drawLayer { signal in
      signal.opacity = frame.signalOpacity
      signal.clip(to: clip)
      if geometry.waveOpacity > 0 {
        signal.drawLayer { wave in
          let quietInk = 1 - 0.06 * (1 - FleckPillGeometry.clamp(frame.energy / 0.12))
          wave.opacity = geometry.waveOpacity * quietInk
          let waveStart = 112 - 56 * FleckPillMotion.liveWaveFootprint
          let waveEnd = 112 + 56 * FleckPillMotion.liveWaveFootprint
          let core = path(geometry.core).applying(matrix)
          let lighting = linear(
            [
              (0.0, signalColor.opacity(0)), (0.08, signalColor.opacity(0.4)),
              (0.27, signalColor.opacity(0.93)), (0.5, signalColor),
              (0.73, signalColor.opacity(0.93)), (0.92, signalColor.opacity(0.4)),
              (1.0, signalColor.opacity(0)),
            ],
            start: point(waveStart, 25, transform: matrix),
            end: point(waveEnd, 25, transform: matrix)
          )
          if haloVisible {
            wave.drawLayer { glow in
              glow.opacity = colors.pillBezelIsLight ? 0.16 : 0.26
              glow.addFilter(.blur(radius: 1.05))
              glow.fill(core, with: lighting)
            }
          }
          wave.fill(core, with: lighting)
        }
      }
      if geometry.lineOpacity > 0 {
        signal.drawLayer { line in
          line.opacity = geometry.lineOpacity
          let stroke = path(geometry.line)
          let closureInk = usesPaperGlint ? 1 + 0.5 * (1 - frame.expansion) * frame.processingMix : 1
          if haloVisible {
            let glow = stroked(stroke, width: 0.9, lineCap: .butt)
            if usesPaperGlint {
              line.drawLayer { layer in
                layer.opacity = 0.1
                layer.addFilter(.blur(radius: 1.05))
                layer.fill(glow.applying(matrix), with: .color(signalColor))
              }
            } else {
              drawBlurred(in: line, transform: matrix, radius: 1.4, opacity: 0.1) { layer in
                layer.fill(glow, with: .color(signalColor))
              }
            }
          }
          fillLinearStroke(
            line,
            path: stroke,
            width: 0.72,
            transform: matrix,
            lineCap: .round,
            stops: [
              (0, signalColor.opacity(0.4 * closureInk)),
              (0.12, signalColor.opacity(0.64 * closureInk)),
              (0.88, signalColor.opacity(0.64 * closureInk)),
              (1, signalColor.opacity(0.4 * closureInk)),
            ],
            start: point(76, 0, transform: matrix),
            end: point(148, 0, transform: matrix)
          )
          guard frame.glintOpacity > 0 else { return }
          line.drawLayer { glint in
            glint.opacity = frame.glintOpacity
            let paper = FleckPillMotion.processingGlintRailGeometry(progress: frame.glint)
            let x = usesPaperGlint ? paper.centerX : 76 + 72 * frame.glint
            let y = usesPaperGlint ? colors.paperProcessingGlintY : 26.4
            let radius = usesPaperGlint ? 3 * paper.sigma : 7
            let stops: [(Double, Color)]
            if usesPaperGlint {
              let oneThird: Double = 1.0 / 3
              let twoThirds: Double = 2.0 / 3
              stops = [
                (0.0, signalColor.opacity(0.96)), (oneThird, signalColor.opacity(0.58)),
                (twoThirds, signalColor.opacity(0.13)), (1.0, signalColor.opacity(0.01)),
              ]
            } else {
              stops = [
                (0.0, signalColor), (0.17, signalColor.opacity(0.95)),
                (0.45, signalColor.opacity(0.36)), (1.0, signalColor.opacity(0)),
              ]
            }
            let gradientMatrix = radialMatrix(center: point(x, y), radiusX: radius, radiusY: 2.4, angle: 0, outer: matrix)
            if haloVisible {
              drawBlurred(in: glint, transform: matrix, radius: 1.2, opacity: 0.4) { bloom in
                fillRadial(
                  in: bloom,
                  shape: ellipse(x, y, 2 * radius, 3),
                  transform: radialMatrix(center: point(x, y), radiusX: radius, radiusY: 2.4, angle: 0, outer: .identity),
                  stops: stops
                )
              }
            }
            glint.drawLayer { core in
              core.opacity = 0.84
              fillRadial(
                in: core,
                shape: ellipse(x, y, 2 * radius, 2.1).applying(matrix),
                transform: gradientMatrix,
                stops: stops
              )
            }
            fillRadialStroke(
              glint,
              path: stroke,
              width: 0.9,
              transform: matrix,
              gradientTransform: gradientMatrix,
              stops: stops
            )
          }
        }
      }
    }
  }

  private static func linear(
    _ stops: [(Double, Color)],
    start: CGPoint,
    end: CGPoint
  ) -> GraphicsContext.Shading {
    .linearGradient(Gradient(stops: stops.map { .init(color: $0.1, location: $0.0) }), startPoint: start, endPoint: end)
  }

  private static func fillLinearStroke(
    _ context: GraphicsContext,
    path: Path,
    width: Double,
    transform: CGAffineTransform,
    lineCap: CGLineCap = .butt,
    stops: [(Double, Color)],
    start: CGPoint,
    end: CGPoint
  ) {
    context.fill(
      stroked(path, width: width, lineCap: lineCap).applying(transform),
      with: linear(stops, start: start, end: end)
    )
  }

  private static func fillRadialStroke(
    _ context: GraphicsContext,
    path: Path,
    width: Double,
    transform: CGAffineTransform,
    gradientTransform: CGAffineTransform,
    stops: [(Double, Color)]
  ) {
    fillRadial(
      in: context,
      shape: stroked(path, width: width, lineCap: .round).applying(transform),
      transform: gradientTransform,
      stops: stops
    )
  }

  private static func fillRadial(
    in context: GraphicsContext,
    shape: Path,
    transform: CGAffineTransform,
    stops: [(Double, Color)]
  ) {
    guard abs(transform.a * transform.d - transform.b * transform.c) > 0.000001 else { return }
    var gradient = context
    gradient.concatenate(transform)
    gradient.fill(
      shape.applying(transform.inverted()),
      with: .radialGradient(
        Gradient(stops: stops.map { .init(color: $0.1, location: $0.0) }),
        center: .zero,
        startRadius: 0,
        endRadius: 1
      )
    )
  }

  private static func drawBlurred(
    in context: GraphicsContext,
    transform: CGAffineTransform,
    radius: Double,
    opacity: Double,
    draw: (GraphicsContext) -> Void
  ) {
    var transformed = context
    transformed.concatenate(transform)
    transformed.drawLayer { layer in
      layer.opacity = opacity
      layer.addFilter(.blur(radius: radius))
      draw(layer)
    }
  }

  private static func stroked(
    _ path: Path,
    width: Double,
    lineCap: CGLineCap = .butt
  ) -> Path {
    path.strokedPath(StrokeStyle(
      lineWidth: width,
      lineCap: lineCap == .round ? .round : .butt,
      lineJoin: .miter
    ))
  }

  static func path(_ vector: FleckPillVectorPath) -> Path {
    let result = CGMutablePath()
    for command in vector.commands {
      switch command {
      case .move(let point):
        result.move(to: cgPoint(point))
      case .line(let point):
        result.addLine(to: cgPoint(point))
      case .cubic(let first, let second, let end):
        result.addCurve(to: cgPoint(end), control1: cgPoint(first), control2: cgPoint(second))
      case .close:
        result.closeSubpath()
      }
    }
    return Path(result)
  }

  private static func path(_ data: String) -> Path {
    var tokens = data.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    let result = CGMutablePath()
    while !tokens.isEmpty {
      let command = tokens.removeFirst()
      switch command {
      case "M":
        result.move(to: CGPoint(x: number(tokens.removeFirst()), y: number(tokens.removeFirst())))
      case "L":
        result.addLine(to: CGPoint(x: number(tokens.removeFirst()), y: number(tokens.removeFirst())))
      case "C":
        let first = CGPoint(x: number(tokens.removeFirst()), y: number(tokens.removeFirst()))
        let second = CGPoint(x: number(tokens.removeFirst()), y: number(tokens.removeFirst()))
        let end = CGPoint(x: number(tokens.removeFirst()), y: number(tokens.removeFirst()))
        result.addCurve(to: end, control1: first, control2: second)
      case "Z":
        result.closeSubpath()
      default:
        return Path(result)
      }
    }
    return Path(result)
  }

  private static func ellipse(_ x: Double, _ y: Double, _ radiusX: Double, _ radiusY: Double) -> Path {
    Path(ellipseIn: CGRect(
      x: x - radiusX,
      y: y - radiusY,
      width: radiusX * 2,
      height: radiusY * 2
    ))
  }

  private static func radialMatrix(
    center: CGPoint,
    radiusX: Double,
    radiusY: Double,
    angle: Double,
    outer: CGAffineTransform
  ) -> CGAffineTransform {
    let radians = angle * Double.pi / 180
    let cosine = cos(radians)
    let sine = sin(radians)
    return CGAffineTransform(
      a: outer.a * radiusX * cosine,
      b: outer.d * radiusX * sine,
      c: outer.a * -radiusY * sine,
      d: outer.d * radiusY * cosine,
      tx: outer.a * center.x + outer.tx,
      ty: outer.d * center.y + outer.ty
    )
  }

  private static func viewMatrix(
    shell: FleckPillTransform = FleckPillTransform(translateX: 0, translateY: 0, scaleX: 1, scaleY: 1),
    light: FleckPillTransform? = nil,
    yOffset: CGFloat = 0
  ) -> CGAffineTransform {
    let inner = light ?? FleckPillTransform(translateX: 0, translateY: 0, scaleX: 1, scaleY: 1)
    let scale = FleckPillGeometry.artworkScale
    return CGAffineTransform(
      a: scale * shell.scaleX * inner.scaleX,
      b: 0,
      c: 0,
      d: scale * shell.scaleY * inner.scaleY,
      tx: scale * (8 + shell.translateX + shell.scaleX * inner.translateX),
      ty: yOffset + scale * (12 + shell.translateY + shell.scaleY * inner.translateY)
    )
  }

  private static func transformOffset(
    matrix: CGAffineTransform,
    x: Double,
    y: Double
  ) -> FleckPillTransform {
    FleckPillTransform(
      translateX: matrix.tx / FleckPillGeometry.artworkScale - 8 + x,
      translateY: matrix.ty / FleckPillGeometry.artworkScale - 12
        + matrix.d / FleckPillGeometry.artworkScale * y,
      scaleX: matrix.a / FleckPillGeometry.artworkScale,
      scaleY: matrix.d / FleckPillGeometry.artworkScale
    )
  }

  private static func point(_ x: Double, _ y: Double, transform: CGAffineTransform = .identity) -> CGPoint {
    CGPoint(
      x: transform.a * x + transform.c * y + transform.tx,
      y: transform.b * x + transform.d * y + transform.ty
    )
  }

  private static func cgPoint(_ point: FleckPillPoint) -> CGPoint {
    CGPoint(
      x: FleckPillVectorPath.canonical(point.x),
      y: FleckPillVectorPath.canonical(point.y)
    )
  }

  private static func number(_ value: String) -> CGFloat {
    CGFloat(Double(value) ?? 0)
  }
}

func drawFleckErrorRepairProgress(
  _ sample: FleckErrorRepairSample,
  increaseContrast: Bool,
  reduceTransparency: Bool,
  colors: FleckRailColors,
  layout: FleckErrorLayout,
  centerX: Double? = nil,
  in context: GraphicsContext
) {
  FleckPillPainter.drawErrorRepairProgress(
    sample,
    increaseContrast: increaseContrast,
    reduceTransparency: reduceTransparency,
    colors: colors,
    layout: layout,
    centerX: centerX,
    in: context
  )
}

extension FleckPillPainter {
  fileprivate static func glassPath(_ fill: FleckPillVectorPath) -> Path {
    path(fill)
  }

  fileprivate static func glassViewMatrix(shell: FleckPillTransform) -> CGAffineTransform {
    viewMatrix(shell: shell)
  }
}
#endif
