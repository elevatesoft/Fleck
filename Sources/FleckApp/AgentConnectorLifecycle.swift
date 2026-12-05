#if os(macOS)
  enum AgentConnectorLifecycleStatus: Equatable, Sendable {
    case pending
    case preparing
    case ready
    case failed(String)

    var isReady: Bool { self == .ready }

    var isPreparing: Bool { self == .preparing }

    var failureMessage: String? {
      guard case .failed(let message) = self else { return nil }
      return message
    }
  }
#endif
