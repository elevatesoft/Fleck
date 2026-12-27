import Foundation

public enum OnboardingStep: String, Codable, CaseIterable, Sendable {
  case welcome
  case firstNote
  case models
  case dictationAccess
  case dictationKey
  case dictationTry
  case agents
  case finish

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let value = try container.decode(String.self)
    guard let step = Self(rawValue: value) ?? Self.retiredStep(value) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Unknown onboarding step \(value)"
      )
    }
    self = step
  }

  private static func retiredStep(_ value: String) -> Self? {
    switch value {
    case "dictation", "permissions": .dictationAccess
    case "dictationSaved": .agents
    case "getFleck": .finish
    default: nil
    }
  }

  fileprivate var firstFlowName: String {
    switch self {
    case .welcome: "welcome"
    case .firstNote: "firstNote"
    case .models: "dictation"
    case .dictationAccess, .dictationKey, .dictationTry: "permissions"
    case .agents, .finish: "getFleck"
    }
  }
}

public struct OnboardingProgress: Codable, Equatable, Sendable {
  public static let currentFlowVersion = 2

  public enum Status: Codable, Equatable, Sendable {
    case inProgress(step: OnboardingStep)
    case completed
    case existingUserExempt
  }

  public var flowVersion: Int
  public var status: Status

  public init(
    flowVersion: Int = currentFlowVersion,
    status: Status
  ) {
    self.flowVersion = flowVersion
    self.status = status
  }

  private enum CodingKeys: String, CodingKey {
    case flowVersion, status, permissionCursor, step
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    flowVersion = try container.decode(Int.self, forKey: .flowVersion)
    status = try container.decode(Status.self, forKey: .status)
    if case .inProgress = status,
      let step = try? container.decodeIfPresent(OnboardingStep.self, forKey: .step)
    {
      status = .inProgress(step: step)
    }
  }

  /// Fleck 1.x and early 2.0.0 betas reject all preferences without
  /// `permissionCursor` and one of their own step names in `status`.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(flowVersion, forKey: .flowVersion)
    try container.encode("microphone", forKey: .permissionCursor)
    if case .inProgress(let step) = status {
      try container.encode(["inProgress": ["step": step.firstFlowName]], forKey: .status)
      try container.encode(step, forKey: .step)
    } else {
      try container.encode(status, forKey: .status)
    }
  }
}
