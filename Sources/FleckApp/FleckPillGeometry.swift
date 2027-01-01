#if os(macOS)
import AppKit
import CoreText
import Foundation

enum FleckPillPose: String, CaseIterable, Sendable {
  case standby
  case activating
  case listening
  case processing
}

struct FleckPillPoint: Equatable, Sendable {
  var x: Double
  var y: Double
}

enum FleckPillPathCommand: Equatable, Sendable {
  case move(FleckPillPoint)
  case line(FleckPillPoint)
  case cubic(FleckPillPoint, FleckPillPoint, FleckPillPoint)
  case close
}

struct FleckPillVectorPath: Equatable, Sendable {
  var commands: [FleckPillPathCommand]

  var data: String {
    commands.map { command in
      switch command {
      case .move(let point):
        "M \(Self.number(point.x)) \(Self.number(point.y))"
      case .line(let point):
        "L \(Self.number(point.x)) \(Self.number(point.y))"
      case .cubic(let first, let second, let end):
        "C \(Self.number(first.x)) \(Self.number(first.y)) "
          + "\(Self.number(second.x)) \(Self.number(second.y)) "
          + "\(Self.number(end.x)) \(Self.number(end.y))"
      case .close:
        "Z"
      }
    }
    .joined(separator: " ")
  }

  func appending(_ other: Self) -> Self {
    Self(commands: commands + other.commands)
  }

  static func canonical(_ value: Double) -> Double {
    (value * 10_000).rounded(.toNearestOrAwayFromZero) / 10_000 + 0
  }

  static func number(_ value: Double) -> String {
    let rounded = (value * 10_000).rounded(.toNearestOrAwayFromZero) / 10_000
    var result = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    while result.last == "0" { result.removeLast() }
    if result.last == "." { result.removeLast() }
    return result == "-0" ? "0" : result
  }
}

struct FleckPillTransform: Equatable, Sendable {
  var translateX: Double
  var translateY: Double
  var scaleX: Double
  var scaleY: Double

  func applying(to point: FleckPillPoint) -> FleckPillPoint {
    FleckPillPoint(
      x: translateX + scaleX * point.x,
      y: translateY + scaleY * point.y
    )
  }

  var data: String {
    "translate(\(FleckPillVectorPath.number(translateX)) \(FleckPillVectorPath.number(translateY))) "
      + "scale(\(FleckPillVectorPath.number(scaleX)) \(FleckPillVectorPath.number(scaleY)))"
  }
}

struct FleckPillShellGeometry: Equatable, Sendable {
  var expansion: Double
  var contour: FleckPillVectorPath
  var fill: FleckPillVectorPath
  var shellTransform: FleckPillTransform
  var lightTransform: FleckPillTransform
  var bodyTop: Double
  var width: Double
  var height: Double
  var scaleY: Double
  var translateY: Double
}

enum FleckPillGeometryError: Error, Equatable {
  case curveNeedsTwoPoints
  case unknownPose(String)
}

enum FleckPillGeometry {
  static let artworkScale = 0.75
  static let canvasSize = (width: 180.0, height: 39.0)
  static let baseline = 40.0

  private static let standbyCoordinates: [Double] = [
    83, 40, 94.5, 40, 96.5, 36.5, 101.5, 32.5,
    105.1, 29.2, 107.7, 28, 112, 28, 112, 28,
    116.3, 28, 118.9, 29.2, 122.5, 32.5,
    127.5, 36.5, 129.5, 40, 141, 40,
  ]

  private static let activeCoordinates: [Double] = [
    0, 40, 24, 40, 33, 37.2, 42, 21.5,
    50, 7, 55.5, 0, 77, 0, 147, 0,
    168.5, 0, 174, 7, 182, 21.5,
    191, 37.2, 200, 40, 224, 40,
  ]

  static func finite(_ value: Double, fallback: Double = 0) -> Double {
    value.isFinite ? value : fallback
  }

  static func clamp(_ value: Double, lower: Double = 0, upper: Double = 1) -> Double {
    min(upper, max(lower, finite(value)))
  }

  static func mix(_ first: Double, _ second: Double, _ progress: Double) -> Double {
    if progress == 0 { return first }
    if progress == 1 { return second }
    return first + (second - first) * progress
  }

  static func rounded4(_ value: Double) -> Double {
    (value * 10_000).rounded(.toNearestOrAwayFromZero) / 10_000
  }

  static func smooth(_ value: Double) -> Double {
    let x = clamp(value)
    return x * x * x * (x * (x * 6 - 15) + 10)
  }

  static func shell(expansion: Double) -> FleckPillShellGeometry {
    let q = clamp(expansion)
    let coordinates = zip(standbyCoordinates, activeCoordinates).map { first, second in
      (q == 0 ? first : (q == 1 ? second : mix(first, second, q)))
    }
    var index = 0
    func point() -> FleckPillPoint {
      defer { index += 2 }
      return FleckPillPoint(x: coordinates[index], y: coordinates[index + 1])
    }
    let contour = FleckPillVectorPath(commands: [
      .move(point()),
      .cubic(point(), point(), point()),
      .cubic(point(), point(), point()),
      .line(point()),
      .cubic(point(), point(), point()),
      .cubic(point(), point(), point()),
    ])
    let left = mix(83, 0, q)
    let right = mix(141, 224, q)
    let fill = contour.appending(FleckPillVectorPath(commands: [
      .line(FleckPillPoint(x: right, y: 41)),
      .line(FleckPillPoint(x: left, y: 41)),
      .close,
    ]))
    let scaleY = 1 - 0.075 * q
    let translateY = 3 * q
    let activeLightScaleX = mix(58 / 224, 1, q)
    let activeLightScaleY = mix(0.3, 1, q)
    return FleckPillShellGeometry(
      expansion: q,
      contour: contour,
      fill: fill,
      shellTransform: FleckPillTransform(
        translateX: 0,
        translateY: rounded4(translateY),
        scaleX: 1,
        scaleY: rounded4(scaleY)
      ),
      lightTransform: FleckPillTransform(
        translateX: rounded4(112 * (1 - activeLightScaleX)),
        translateY: rounded4(40 * (1 - activeLightScaleY)),
        scaleX: rounded4(activeLightScaleX),
        scaleY: rounded4(activeLightScaleY)
      ),
      bodyTop: mix(28, 0, q),
      width: mix(43.5, 168, q),
      height: 0.75 * (40 - (translateY + scaleY * mix(28, 0, q))),
      scaleY: scaleY,
      translateY: translateY
    )
  }

  private static let waveBasis = (0...160).map { index in
    let u = Double(index) / 160
    let v = 2 * u - 1
    let envelope = exp(-2.55 * v * v) * pow(max(0, 1 - v * v), 1.65)
    let angle = Double.pi * 2 * (2.15 * v + 1.75 * v * v * v)
    let activation = exp(-19 * v * v) * cos(2.9 * Double.pi * v)
    return (x: 56 + 112 * u, envelope: envelope, angle: angle, activation: activation)
  }

  static func waveSamples(
    energy: Double = 1,
    phase: Double = 0,
    pose: FleckPillPose = .listening
  ) -> [FleckPillPoint] {
    let e = clamp(finite(energy))
    let p = finite(phase)
    return waveBasis.map { sample in
      var y = 26.4
      if sample.envelope > 0 && e > 0 {
        let carrierValue = cos(sample.angle + p)
        let baseCarrier = 0.75 * carrierValue + 0.25 * carrierValue * carrierValue
        let carrier = baseCarrier > 0.5
          ? baseCarrier + 2 * pow(baseCarrier - 0.5, 2) * (1 - baseCarrier)
          : baseCarrier
        let value = pose == .activating ? sample.activation : sample.envelope * carrier
        y -= 16.4 * e * value
      }
      return FleckPillPoint(x: sample.x, y: y)
    }
  }

  static func curve(
    _ points: [FleckPillPoint],
    move: Bool = true
  ) throws -> FleckPillVectorPath {
    guard points.count >= 2 else { throw FleckPillGeometryError.curveNeedsTwoPoints }
    return curveUnchecked(points, move: move)
  }

  static func ribbon(
    _ points: [FleckPillPoint],
    width: Double = 1.05
  ) throws -> FleckPillVectorPath {
    guard points.count >= 2 else { throw FleckPillGeometryError.curveNeedsTwoPoints }
    return ribbonUnchecked(points, width: width)
  }

  #if DEBUG
  static func pose(named name: String) throws -> FleckPillMotionFrame {
    guard let pose = FleckPillPose(rawValue: name) else {
      throw FleckPillGeometryError.unknownPose(name)
    }
    return FleckPillMotion.sample(FleckPillMotion.anchors[pose]!)
  }
  #endif

  static func curveUnchecked(
    _ points: [FleckPillPoint],
    move: Bool = true
  ) -> FleckPillVectorPath {
    var commands: [FleckPillPathCommand] = move ? [.move(points[0])] : []
    for index in 0..<(points.count - 1) {
      let before = points[max(0, index - 1)]
      let start = points[index]
      let end = points[index + 1]
      let after = points[min(points.count - 1, index + 2)]
      commands.append(.cubic(
        FleckPillPoint(
          x: start.x + (end.x - before.x) / 6,
          y: start.y + (end.y - before.y) / 6
        ),
        FleckPillPoint(
          x: end.x - (after.x - start.x) / 6,
          y: end.y - (after.y - start.y) / 6
        ),
        end
      ))
    }
    return FleckPillVectorPath(commands: commands)
  }

  static func ribbonUnchecked(
    _ points: [FleckPillPoint],
    width: Double
  ) -> FleckPillVectorPath {
    var top: [FleckPillPoint] = []
    var bottom: [FleckPillPoint] = []
    for index in points.indices {
      let point = points[index]
      let before = points[max(0, index - 1)]
      let after = points[min(points.count - 1, index + 1)]
      let dx = after.x - before.x
      let dy = after.y - before.y
      let length = hypot(dx, dy)
      let divisor = length == 0 ? 1 : length
      let u = Double(index) / Double(points.count - 1)
      let taper = pow(sin(Double.pi * u), 1.7)
      let half = (0.045 + width * taper) * 0.5
      top.append(FleckPillPoint(
        x: point.x + dy / divisor * half,
        y: point.y - dx / divisor * half
      ))
      bottom.append(FleckPillPoint(
        x: point.x - dy / divisor * half,
        y: point.y + dx / divisor * half
      ))
    }
    let reversedBottom = Array(bottom.reversed())
    var commands = curveUnchecked(top).commands
    commands.append(.line(reversedBottom[0]))
    commands += curveUnchecked(reversedBottom, move: false).commands
    commands.append(.close)
    return FleckPillVectorPath(commands: commands)
  }
}

enum FleckErrorShellTarget: String, CaseIterable, Sendable {
  case standby
  case activating

  var expansion: Double { self == .standby ? 0 : 1 }
  var width: Double { self == .standby ? 43.5 : 168 }
  var height: Double { self == .standby ? 9 : 27.75 }
}

struct FleckErrorLayout: Equatable, Sendable {
  let isRouting: Bool
  let usesPaperV6: Bool
  let canvasWidth: Double
  let canvasHeight: Double
  let visibleWidth: Double
  let visibleHeight: Double
  let baseline: Double
  let scale: Double
  let verticalFactor: Double
  let topInset: Double
  let artworkWidth: Double
  let centerExtension: Double
  let artworkPadding: Double
  let messageCenterX: Double
  let contentCenterY: Double
  let contentGap: Double
  let trailingSpacing: Double
  let buttonX: Double
  let buttonY: Double
  let buttonWidth: Double
  let buttonHeight: Double
  let buttonFaceX: Double
  let buttonFaceY: Double
  let buttonFaceWidth: Double
  let buttonFaceHeight: Double
  let chooserWidth: Double
  let chooserHeight: Double

  var canvasSize: CGSize { CGSize(width: canvasWidth, height: canvasHeight) }

  var messageTextCenterY: Double {
    isRouting ? 43.5 : contentCenterY
  }

  var actionLabelCenterY: Double {
    buttonFaceHeight / 2
  }

  static let approved = Self()
  static let routing = Self(isRouting: true)
  static func paperV6(message: String, action: String) -> Self {
    let buttonWidth = max(
      FleckErrorGeometry.paperTextWidth(action, font: FleckErrorGeometry.paperActionFont, tracking: -0.13)
        + 2 * FleckErrorGeometry.paperActionPadding(light: false),
      FleckErrorGeometry.paperTextWidth(action, font: FleckErrorGeometry.paperLightActionFont, tracking: -0.13)
        + 2 * FleckErrorGeometry.paperActionPadding(light: true)
    )
    let messageWidth = max(
      FleckErrorGeometry.paperTextWidth(message, font: FleckErrorGeometry.paperMessageFont, tracking: -0.14),
      FleckErrorGeometry.paperTextWidth(message, font: FleckErrorGeometry.paperLightMessageFont, tracking: -0.14)
    )
    return Self(paperContent: (messageWidth + 12 + buttonWidth, buttonWidth))
  }

  func placement(
    messageWidth: Double,
    trailingWidth: Double?
  ) -> (messageCenterX: Double, trailingCenterX: Double?) {
    guard let trailingWidth else { return (canvasWidth / 2, nil) }
    if isRouting, trailingWidth == chooserWidth {
      return (messageCenterX, 354)
    }
    let group = messageWidth + contentGap + trailingWidth
    let left = (canvasWidth - group) / 2
    return (left + messageWidth / 2, left + messageWidth + contentGap + trailingWidth / 2)
  }

  private init(isRouting: Bool = false, paperContent: (width: Double, buttonWidth: Double)? = nil) {
    let usesPaperV6 = paperContent != nil
    self.isRouting = isRouting
    self.usesPaperV6 = usesPaperV6
    canvasWidth = paperContent.map { 219 + $0.width } ?? (isRouting ? 550 : 404)
    canvasHeight = usesPaperV6 ? 56 : (isRouting ? 79 : 62)
    visibleWidth = usesPaperV6 ? canvasWidth - 12 : (isRouting ? 547.474 : 406.446)
    visibleHeight = usesPaperV6 ? 42 : (isRouting ? 71 : 54)
    baseline = usesPaperV6 ? 56 : (isRouting ? 78.5 : 61.5)
    scale = visibleHeight / 40
    verticalFactor = 1
    topInset = usesPaperV6 ? 14 : 7.5
    artworkWidth = canvasWidth / scale
    centerExtension = artworkWidth - 224
    artworkPadding = 0
    messageCenterX = isRouting ? 209 : 155
    contentCenterY = usesPaperV6 ? 37 : (isRouting ? 44 : 34.5)
    contentGap = usesPaperV6 ? 12 : 14
    trailingSpacing = 8
    buttonWidth = paperContent?.buttonWidth ?? 78
    buttonHeight = usesPaperV6 ? 24 : 26
    buttonX = 230
    buttonY = usesPaperV6 ? 25 : 21.5
    buttonFaceX = 0
    buttonFaceY = 0
    buttonFaceWidth = 78
    buttonFaceHeight = 26
    chooserWidth = 116
    chooserHeight = 28
  }
}

struct FleckErrorShellOrigin: Equatable, Sendable {
  let contour: FleckPillVectorPath
  let width: Double
  let height: Double
  let canvasSize: CGSize
  let settlesOnError: Bool
  let initialContentOpacity: Double
  var progress = 0.0
}

struct FleckErrorShellGeometry: Equatable, Sendable {
  let contour: FleckPillVectorPath
  let fill: FleckPillVectorPath
  let artworkContour: FleckPillVectorPath
  let artworkFill: FleckPillVectorPath
  let width: Double
  let height: Double
  let baseline: Double
  let dismissal: Double
  let target: FleckErrorShellTarget
}

enum FleckErrorButtonPhase: String, CaseIterable, Sendable {
  case `default`
  case hover
  case focus
  case pressed
  case pending
  case copied
  case copyFailed
}

enum FleckErrorButtonInteraction: String, CaseIterable, Sendable {
  case idle
  case hover
  case focus
  case pressed
}

struct FleckErrorButtonStops: Equatable, Sendable {
  let fill: [Double]
  let rim: [Double]

  func interpolated(to other: Self, progress: Double) -> Self {
    let progress = min(max(progress, 0), 1)
    return Self(
      fill: zip(fill, other.fill).map { FleckPillGeometry.mix($0, $1, progress) },
      rim: zip(rim, other.rim).map { FleckPillGeometry.mix($0, $1, progress) }
    )
  }
}

struct FleckErrorButtonColor: Equatable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  init(hex: String) {
    let value = UInt32(String(hex.dropFirst()), radix: 16) ?? 0
    red = Double((value >> 16) & 0xFF) / 255
    green = Double((value >> 8) & 0xFF) / 255
    blue = Double(value & 0xFF) / 255
  }

  init(red: Double, green: Double, blue: Double) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  var hex: String {
    String(
      format: "#%02x%02x%02x",
      Int((red * 255).rounded()),
      Int((green * 255).rounded()),
      Int((blue * 255).rounded())
    )
  }

  func interpolated(to other: Self, progress: Double) -> Self {
    let progress = min(max(progress, 0), 1)
    return Self(
      red: FleckPillGeometry.mix(red, other.red, progress),
      green: FleckPillGeometry.mix(green, other.green, progress),
      blue: FleckPillGeometry.mix(blue, other.blue, progress)
    )
  }
}

struct FleckErrorButtonFeedback: Equatable, Sendable {
  let fill: [Double]
  let rim: [Double]
  let reflection: Double
  let scale: Double
  let color: FleckErrorButtonColor

  var colorHex: String { color.hex }
  var stops: FleckErrorButtonStops { FleckErrorButtonStops(fill: fill, rim: rim) }

  init(fill: [Double], rim: [Double], reflection: Double, scale: Double, colorHex: String) {
    self.init(
      fill: fill,
      rim: rim,
      reflection: reflection,
      scale: scale,
      color: FleckErrorButtonColor(hex: colorHex)
    )
  }

  private init(fill: [Double], rim: [Double], reflection: Double, scale: Double, color: FleckErrorButtonColor) {
    self.fill = fill
    self.rim = rim
    self.reflection = reflection
    self.scale = scale
    self.color = color
  }

  func interpolated(to other: Self, progress: Double) -> Self {
    let progress = min(max(progress, 0), 1)
    return Self(
      fill: zip(fill, other.fill).map { FleckPillGeometry.mix($0, $1, progress) },
      rim: zip(rim, other.rim).map { FleckPillGeometry.mix($0, $1, progress) },
      reflection: FleckPillGeometry.mix(reflection, other.reflection, progress),
      scale: FleckPillGeometry.mix(scale, other.scale, progress),
      color: color.interpolated(to: other.color, progress: progress)
    )
  }
}

enum FleckErrorGeometry {
  static let messageSize = 13.0
  static let actionSize = 12.0
  static let messageGap = 14.0
  static let messageColorHex = "#c7c8ca"
  static let defaultActionColorHex = "#ced0d1"
  static let pressDuration = 0.07
  static let buttonFillRimDuration = 0.09
  static let buttonColorReflectionDuration = 0.11
  static let retryMorphDuration = 0.32
  static let labelFadeDuration = 0.12
  static let copiedHoldDuration = 0.7
  static let dismissalDuration = FleckPillLivePresentationModel.closeDuration
  static let contentExitDuration = 0.11
  static let repairProgressScale = 0.75
  static let repairProgressSourceCenterX = 112.0
  static let repairProgressSourceCenterY = 26.4

  static var paperMessageFont: NSFont { paperFont(size: 14, weight: 355, fallback: .regular) }
  static var paperActionFont: NSFont { paperFont(size: 13, weight: 420, fallback: .medium) }
  static var paperLightMessageFont: NSFont { paperFont(size: 14, weight: 390, fallback: .regular) }
  static var paperLightActionFont: NSFont { paperFont(size: 13, weight: 450, fallback: .medium) }
  static func paperActionPadding(light: Bool) -> Double { light ? 12 : 12.25 }

  private static func paperFont(size: CGFloat, weight: Int, fallback: NSFont.Weight) -> NSFont {
    let system = NSFont.systemFont(ofSize: size, weight: fallback)
    let variable = system as CTFont
    let axes = (CTFontCopyVariationAxes(variable) as? [NSDictionary]) ?? []
    let opticalSize = 0x6f70737a
    let weightAxis = 0x77676874
    let widthAxis = 0x77647468
    let identifiers = axes.compactMap { $0[kCTFontVariationAxisIdentifierKey] as? Int }
    guard identifiers.contains(opticalSize), identifiers.contains(weightAxis) else { return system }
    var variations: [Int: Double] = [opticalSize: 20.5, weightAxis: Double(weight)]
    if identifiers.contains(widthAxis) { variations[widthAxis] = 102.8 }
    let descriptor = CTFontDescriptorCreateCopyWithAttributes(
      CTFontCopyFontDescriptor(variable),
      [kCTFontVariationAttribute as String: variations] as CFDictionary
    )
    return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
  }

  fileprivate static func paperTextWidth(_ text: String, font: NSFont, tracking: Double) -> Double {
    Double(NSAttributedString(
      string: text, attributes: [.font: font, .kern: tracking]
    ).size().width)
  }

  static func messageWidth(_ text: String, weight: NSFont.Weight = .regular) -> Double {
    let font = NSFont.systemFont(ofSize: CGFloat(messageSize), weight: weight)
    let measured = Double((text as NSString).size(withAttributes: [.font: font]).width)
    return measured.isFinite ? measured : 0
  }

  static func repairProgressTransform(
    layout: FleckErrorLayout = .approved,
    centerX: Double? = nil
  ) -> CGAffineTransform {
    let scale = CGFloat(repairProgressScale)
    return CGAffineTransform(
      a: scale,
      b: 0,
      c: 0,
      d: scale,
      tx: CGFloat(
        (centerX ?? layout.buttonX + layout.buttonWidth / 2)
          - repairProgressSourceCenterX * repairProgressScale
      ),
      ty: CGFloat(
        layout.messageTextCenterY
          - repairProgressSourceCenterY * repairProgressScale
      )
    )
  }

  static func reflectionOpacity(dismissal: Double) -> Double {
    1 - FleckPillGeometry.clamp(dismissal)
  }

  static func reflectionTransform(
    for shell: FleckErrorShellGeometry,
    layout: FleckErrorLayout = .approved
  ) -> CGAffineTransform {
    let scaleX = shell.width / layout.visibleWidth
    let scaleY = shell.height / layout.visibleHeight
    return CGAffineTransform(
      a: layout.scale * scaleX,
      b: 0,
      c: 0,
      d: layout.scale * layout.verticalFactor * scaleY,
      tx: layout.artworkPadding + layout.scale * layout.artworkWidth / 2 * (1 - scaleX),
      ty: layout.topInset + layout.scale * layout.verticalFactor * 40 * (1 - scaleY)
    )
  }

  static func shell(
    dismissal: Double = 0,
    target: FleckErrorShellTarget = .standby,
    origin: FleckErrorShellOrigin? = nil,
    layout: FleckErrorLayout = .approved,
    liveExpansion: Double? = nil
  ) -> FleckErrorShellGeometry {
    let q = FleckPillGeometry.clamp(dismissal)
    let start = logicalErrorContour(layout: layout)
    let live = FleckPillGeometry.shell(expansion: liveExpansion ?? target.expansion)
    let end = normalContour(live, layout: layout)
    let contour: [FleckPillPathCommand]
    let width: Double
    let height: Double
    if let origin {
      let anchored = map(origin.contour) { point in
        FleckPillPoint(x: point.x + layout.canvasWidth / 2, y: point.y + layout.baseline)
      }
      contour = zip(anchored.commands, (origin.settlesOnError ? start : end).commands).map { first, second in
        interpolate(first, second, progress: origin.progress)
      }
      width = FleckPillGeometry.mix(
        origin.width, origin.settlesOnError ? layout.visibleWidth : live.width, origin.progress
      )
      height = FleckPillGeometry.mix(
        origin.height, origin.settlesOnError ? layout.visibleHeight : live.height, origin.progress
      )
    } else {
      contour = zip(start.commands, end.commands).map { first, second in
        interpolate(first, second, progress: q)
      }
      width = FleckPillGeometry.mix(layout.visibleWidth, live.width, q)
      height = FleckPillGeometry.mix(layout.visibleHeight, live.height, q)
    }
    let path = FleckPillVectorPath(commands: contour)
    let left = (layout.artworkWidth - width / layout.scale) / 2
    let right = left + width / layout.scale
    let artworkContour = unmapErrorContour(path, layout: layout)
    let fillBottom = layout.usesPaperV6 ? 40 + 0.7 / layout.scale : 41
    let artworkFill = artworkContour.appending(FleckPillVectorPath(commands: [
      .line(FleckPillPoint(x: right, y: fillBottom)),
      .line(FleckPillPoint(x: left, y: fillBottom)),
      .close,
    ]))
    let fill = path.appending(FleckPillVectorPath(commands: [
      .line(errorPoint(FleckPillPoint(x: right, y: fillBottom), layout: layout)),
      .line(errorPoint(FleckPillPoint(x: left, y: fillBottom), layout: layout)),
      .close,
    ]))
    return FleckErrorShellGeometry(
      contour: path,
      fill: fill,
      artworkContour: artworkContour,
      artworkFill: artworkFill,
      width: width,
      height: height,
      baseline: layout.baseline,
      dismissal: q,
      target: target
    )
  }

  private static func channels(_ hex: UInt32) -> [Double] {
    [
      Double((hex >> 16) & 0xFF) / 255,
      Double((hex >> 8) & 0xFF) / 255,
      Double(hex & 0xFF) / 255,
    ]
  }

  static func buttonFeedback(
    for phase: FleckErrorButtonPhase,
    liquidGlass: Bool = false,
    lightAppearance: Bool = false
  ) -> FleckErrorButtonFeedback {
    let feedback = buttonFeedbackForDarkSolid(phase)
    guard lightAppearance || liquidGlass else { return feedback }
    let solidRest = buttonFeedbackForDarkSolid(.default)
    func flatColor(_ hex: UInt32, with phase: [Double], from rest: [Double]) -> [Double] {
      zip(zip(channels(hex), phase), rest).map {
        FleckPillGeometry.clamp($0.0.0 + $0.0.1 - $0.1)
      }
    }
    return FleckErrorButtonFeedback(
      fill: flatColor(lightAppearance ? 0xE3E7EA : 0x212830, with: feedback.fill, from: solidRest.fill),
      rim: flatColor(lightAppearance ? 0xA9B3BA : 0x424E58, with: feedback.rim, from: solidRest.rim),
      reflection: 0,
      scale: feedback.scale,
      colorHex: lightAppearance ? "#22282D" : "#CED0D1"
    )
  }

  private static func buttonFeedbackForDarkSolid(_ phase: FleckErrorButtonPhase) -> FleckErrorButtonFeedback {
    switch phase {
    case .default, .copyFailed:
      FleckErrorButtonFeedback(
        fill: channels(0x141416), rim: channels(0x242426),
        reflection: 0, scale: 1, colorHex: defaultActionColorHex
      )
    case .hover, .focus:
      FleckErrorButtonFeedback(
        fill: channels(0x19191C), rim: channels(0x313134),
        reflection: 0, scale: 1, colorHex: "#ededee"
      )
    case .pressed:
      FleckErrorButtonFeedback(
        fill: channels(0x1D1D20), rim: channels(0x38383C),
        reflection: 0, scale: 76.0 / 78, colorHex: "#e4e5e7"
      )
    case .pending:
      FleckErrorButtonFeedback(
        fill: channels(0x141416), rim: channels(0x242426),
        reflection: 0, scale: 1, colorHex: "#b6b7b9"
      )
    case .copied:
      FleckErrorButtonFeedback(
        fill: channels(0x171719), rim: channels(0x2D2D30),
        reflection: 0, scale: 1, colorHex: "#d8dadb"
      )
    }
  }

  static func interpolatedButtonFeedback(
    from: FleckErrorButtonPhase,
    to: FleckErrorButtonPhase,
    progress: Double
  ) -> FleckErrorButtonFeedback {
    buttonFeedback(for: from).interpolated(to: buttonFeedback(for: to), progress: progress)
  }

  private static func logicalErrorContour(layout: FleckErrorLayout) -> FleckPillVectorPath {
    let center = layout.canvasWidth / 2
    func left(_ x: Double, _ y: Double) -> FleckPillPoint {
      FleckPillPoint(x: x, y: y)
    }
    func right(_ x: Double, _ y: Double) -> FleckPillPoint {
      FleckPillPoint(x: 2 * center - x, y: y)
    }
    let base = layout.baseline
    let top = layout.topInset
    if layout.usesPaperV6 {
      return FleckPillVectorPath(commands: [
        .move(left(6, base)),
        .cubic(left(33.24, base), left(43.46, 53.06), left(53.68, 36.57)),
        .cubic(left(62.76, 21.35), left(69, top), left(93.41, top)),
        .line(right(93.41, top)),
        .cubic(right(69, top), right(62.76, 21.35), right(53.68, 36.57)),
        .cubic(right(43.46, 53.06), right(33.24, base), right(6, base)),
      ])
    }
    if layout.isRouting {
      return FleckPillVectorPath(commands: [
        .move(left(1.263, base)),
        .cubic(left(31.541, 75.993), left(74.577, 88.927), left(100.700, 43.987)),
        .cubic(left(126.478, -1.890), left(159.668, 9.622), left(187.197, top)),
        .line(right(187.197, top)),
        .cubic(right(159.668, 9.622), right(126.478, -1.890), right(100.700, 43.987)),
        .cubic(right(74.577, 88.927), right(31.541, 75.993), right(1.263, base)),
      ])
    }
    let lift = base - 61.5
    return FleckPillVectorPath(commands: [
      .move(left(-1.223, base)),
      .cubic(left(30.888, base), left(57.023, base), left(67.854, 44.361 + lift)),
      .cubic(left(89.612, 9.929 + lift), left(98.555, top), left(128.263, top)),
      .line(right(128.263, top)),
      .cubic(right(98.555, top), right(89.612, 9.929 + lift), right(67.854, 44.361 + lift)),
      .cubic(right(57.023, base), right(30.888, base), right(-1.223, base)),
    ])
  }

  static func freeze(
    _ shell: FleckErrorShellGeometry,
    layout: FleckErrorLayout,
    canvasSize: CGSize,
    settlesOnError: Bool,
    initialContentOpacity: Double
  ) -> FleckErrorShellOrigin {
    FleckErrorShellOrigin(
      contour: map(shell.contour) { point in
        FleckPillPoint(x: point.x - layout.canvasWidth / 2, y: point.y - layout.baseline)
      },
      width: shell.width,
      height: shell.height,
      canvasSize: canvasSize,
      settlesOnError: settlesOnError,
      initialContentOpacity: initialContentOpacity
    )
  }

  private static func normalContour(
    _ shell: FleckPillShellGeometry,
    layout: FleckErrorLayout
  ) -> FleckPillVectorPath {
    return map(shell.contour) { point in
      let adjusted = shell.shellTransform.applying(to: point)
      return FleckPillPoint(
        x: layout.canvasWidth / 2 + (point.x - 112) * FleckPillGeometry.artworkScale,
        y: layout.baseline + (adjusted.y - FleckPillGeometry.baseline) * FleckPillGeometry.artworkScale
      )
    }
  }

  private static func errorPoint(_ point: FleckPillPoint, layout: FleckErrorLayout) -> FleckPillPoint {
    FleckPillPoint(
      x: layout.artworkPadding + point.x * layout.scale,
      y: layout.topInset + point.y * layout.verticalFactor * layout.scale
    )
  }

  private static func unmapErrorContour(
    _ path: FleckPillVectorPath,
    layout: FleckErrorLayout
  ) -> FleckPillVectorPath {
    map(path) { point in
      FleckPillPoint(
        x: (point.x - layout.artworkPadding) / layout.scale,
        y: (point.y - layout.topInset) / (layout.verticalFactor * layout.scale)
      )
    }
  }

  private static func interpolate(
    _ first: FleckPillPathCommand,
    _ second: FleckPillPathCommand,
    progress: Double
  ) -> FleckPillPathCommand {
    switch (first, second) {
    case (.move(let first), .move(let second)):
      .move(mix(first, second, progress))
    case (.line(let first), .line(let second)):
      .line(mix(first, second, progress))
    case (.cubic(let firstA, let firstB, let firstEnd), .cubic(let secondA, let secondB, let secondEnd)):
      .cubic(
        mix(firstA, secondA, progress),
        mix(firstB, secondB, progress),
        mix(firstEnd, secondEnd, progress)
      )
    case (.close, .close):
      .close
    default:
      first
    }
  }

  private static func map(
    _ path: FleckPillVectorPath,
    _ transform: (FleckPillPoint) -> FleckPillPoint
  ) -> FleckPillVectorPath {
    FleckPillVectorPath(commands: path.commands.map { command in
      switch command {
      case .move(let point): .move(transform(point))
      case .line(let point): .line(transform(point))
      case .cubic(let first, let second, let end):
        .cubic(transform(first), transform(second), transform(end))
      case .close: .close
      }
    })
  }
  private static func mix(_ first: FleckPillPoint, _ second: FleckPillPoint, _ progress: Double) -> FleckPillPoint {
    FleckPillPoint(
      x: FleckPillGeometry.mix(first.x, second.x, progress),
      y: FleckPillGeometry.mix(first.y, second.y, progress)
    )
  }
}
#endif
