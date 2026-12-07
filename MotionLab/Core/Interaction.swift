import Foundation

public struct MotionContext: Equatable {
    public var isVisible: Bool
    public var isSceneActive: Bool
    public var reduceMotion: Bool
    public var isLowPower: Bool

    public init(isVisible: Bool, isSceneActive: Bool, reduceMotion: Bool, isLowPower: Bool = false) {
        self.isVisible = isVisible
        self.isSceneActive = isSceneActive
        self.reduceMotion = reduceMotion
        self.isLowPower = isLowPower
    }

    public var canPresent: Bool { isVisible && isSceneActive }
    public var allowsSpatialMotion: Bool { canPresent && !reduceMotion }
    public var allowsDecorativeMotion: Bool { allowsSpatialMotion && !isLowPower }
}

public struct PressPose: Equatable {
    public let isEngaged: Bool
    public let allowsCompression: Bool

    public init(isPressed: Bool, isEnabled: Bool, isLoading: Bool, context: MotionContext) {
        isEngaged = isPressed && isEnabled && !isLoading && context.canPresent
        allowsCompression = isEngaged && context.allowsSpatialMotion
    }
}

/// Reopening a sheet must not reset this gate. Only an explicit new request changes its lifetime.
public struct SubmissionGate<ID: Equatable> {
    public private(set) var request: ID
    public private(set) var hasSubmitted = false

    public init(request: ID) { self.request = request }

    public mutating func startRequest(_ id: ID) {
        guard request != id else { return }
        request = id
        hasSubmitted = false
    }

    @discardableResult
    public mutating func submit(request id: ID, isEnabled: Bool) -> Bool {
        guard id == request, isEnabled, !hasSubmitted else { return false }
        hasSubmitted = true
        return true
    }
}

/// Gesture previews are local presentation state. Only an explicit commit changes the binding.
public struct SelectionInteraction<Value: Equatable> {
    public private(set) var committed: Value
    public private(set) var preview: Value?
    public private(set) var isDragging = false
    public var displayed: Value { preview ?? committed }

    public init(committed: Value) { self.committed = committed }

    public mutating func begin(at value: Value) {
        isDragging = true
        preview = value
    }

    public mutating func move(to value: Value) {
        guard isDragging else { return }
        preview = value
    }

    @discardableResult
    public mutating func finish(at value: Value) -> Bool {
        guard isDragging else { return false }
        return activate(value)
    }

    public mutating func cancel() {
        isDragging = false
        preview = nil
    }

    @discardableResult
    public mutating func activate(_ value: Value) -> Bool {
        cancel()
        guard committed != value else { return false }
        committed = value
        return true
    }

    public mutating func synchronize(to value: Value) {
        guard committed != value else { return }
        activate(value)
    }
}
