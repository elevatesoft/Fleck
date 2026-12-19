#if os(macOS)
  import Combine
  import Foundation

  /// A `@Published` stand-in whose owner can hold back the `objectWillChange` announcement for one
  /// assignment, or for every assignment when no view reads the property. The projected publisher
  /// still emits every assigned value, so subscribers that watch the property itself are
  /// unaffected.
  @propertyWrapper
  struct QuietlyPublished<Value> {
    private var value: Value
    private let subject: CurrentValueSubject<Value, Never>
    var announcesChanges = true

    init(wrappedValue: Value, announcesChanges: Bool = true) {
      value = wrappedValue
      subject = CurrentValueSubject(wrappedValue)
      self.announcesChanges = announcesChanges
    }

    @available(*, unavailable, message: "QuietlyPublished only works on classes")
    var wrappedValue: Value {
      get { fatalError() }
      set { fatalError() }
    }

    var projectedValue: AnyPublisher<Value, Never> { subject.eraseToAnyPublisher() }

    static subscript<Instance: ObservableObject>(
      _enclosingInstance instance: Instance,
      wrapped wrappedKeyPath: ReferenceWritableKeyPath<Instance, Value>,
      storage storageKeyPath: ReferenceWritableKeyPath<Instance, QuietlyPublished>
    ) -> Value {
      get { instance[keyPath: storageKeyPath].value }
      set {
        if instance[keyPath: storageKeyPath].announcesChanges {
          (instance.objectWillChange as? ObservableObjectPublisher)?.send()
        }
        instance[keyPath: storageKeyPath].value = newValue
        instance[keyPath: storageKeyPath].subject.send(newValue)
      }
    }
  }
#endif
