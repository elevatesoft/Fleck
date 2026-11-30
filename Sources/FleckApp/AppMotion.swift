#if os(macOS)
  import SwiftUI

  enum AppInteractionSource: Equatable {
    case pointer
    case keyboard
    case programmatic
  }

  private struct FleckMotionPreference: EnvironmentKey {
    static let defaultValue = false
  }

  extension EnvironmentValues {
    var fleckMotionPreference: Bool {
      get { self[FleckMotionPreference.self] }
      set { self[FleckMotionPreference.self] = newValue }
    }
  }

  @propertyWrapper
  struct FleckReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.fleckMotionPreference) private var app

    var wrappedValue: Bool { AppMotion.isReduced(system: system, app: app) }
  }

  struct AppMotion {
    static func isReduced(system: Bool, app: Bool) -> Bool { system || app }

    static let pressDuration = 0.10
    static let stateDuration = 0.12
    static let selectionDuration = 0.16
    static let revealDuration = 0.18
    static let surfaceDuration = 0.22
    static let rareDuration = 0.26

    static let quickDuration = pressDuration
    static let standardDuration = selectionDuration

    let reduceMotion: Bool

    var press: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.pressDuration)
    }

    var state: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.stateDuration)
    }

    var selection: Animation? {
      reduceMotion ? nil : .easeInOut(duration: Self.selectionDuration)
    }

    var reveal: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.revealDuration)
    }

    var surface: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.surfaceDuration)
    }

    var rare: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.rareDuration)
    }

    var quick: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.quickDuration)
    }

    var standard: Animation? {
      reduceMotion ? nil : .easeOut(duration: Self.standardDuration)
    }

    var spatial: Animation? {
      standard
    }

    var pressScale: CGFloat {
      reduceMotion ? 1 : 0.97
    }

    var offset: CGFloat {
      reduceMotion ? 0 : 4
    }

    func allowsSpatialMotion(for source: AppInteractionSource) -> Bool {
      !reduceMotion && source == .pointer
    }

    func presentationAnimation(for source: AppInteractionSource) -> Animation? {
      switch source {
      case .keyboard:
        return nil
      case .programmatic:
        return state
      case .pointer:
        return surface
      }
    }
  }
#endif
