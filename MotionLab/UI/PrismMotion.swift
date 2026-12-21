import SwiftUI

enum PrismMotion {
    enum Intent {
        case press, release, selection, elevation, close, settle, navigation, sharedElement
        case sheetContent, progress, success, failure, listEdit, appearance
        /// A card drawn out of the stack, the others closing up, and the card laid in front.
        case lift, closeUp, land
        /// A switch's knob, a segmented control's thumb, a colour that is picked.
        case toggle, segment, chip
        /// The signing instrument growing out of the certificate.
        case instrument
    }

    static let retryFade: TimeInterval = 0.20
    static let completionSweep: TimeInterval = 0.60
    static let confirmationDelay: TimeInterval = 0.12
    static let indeterminatePeriod: TimeInterval = 1.40

    static func selectionRelease(velocity: CGFloat, distance: CGFloat, reduceMotion: Bool) -> Animation {
        guard !reduceMotion, abs(distance) > 0.04 else {
            return animation(.selection, reduceMotion: reduceMotion)
        }
        let frequency = 2 * Double.pi / 0.32
        let normalizedVelocity = max(-2, min(3, Double(velocity / distance)))
        return .interpolatingSpring(mass: 1, stiffness: frequency * frequency, damping: 2 * 0.78 * frequency,
                                    initialVelocity: normalizedVelocity)
    }

    static func animation(_ intent: Intent, reduceMotion: Bool = false) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.20)
        }
        switch intent {
        case .press: return .spring(response: 0.13, dampingFraction: 1)
        case .release: return .spring(response: 0.30, dampingFraction: 0.70)
        case .selection: return .spring(response: 0.32, dampingFraction: 0.78)
        case .elevation: return .spring(response: 0.42, dampingFraction: 0.86)
        case .lift: return .spring(response: 0.21, dampingFraction: 1)
        case .closeUp: return .spring(response: 0.363, dampingFraction: 0.95)
        case .land: return .spring(response: 0.39, dampingFraction: 0.90)
        case .close: return .spring(response: 0.39, dampingFraction: 0.92)
        case .toggle: return .spring(response: 0.275, dampingFraction: 0.86)
        case .segment: return .spring(response: 0.32, dampingFraction: 0.90)
        case .chip: return .spring(response: 0.31, dampingFraction: 0.82)
        case .instrument: return .spring(response: 0.46, dampingFraction: 0.92)
        case .settle: return .spring(response: 0.50, dampingFraction: 0.55)
        case .navigation, .sharedElement, .sheetContent:
            return .spring(response: 0.41, dampingFraction: 0.90)
        case .progress: return .spring(response: ProgressCurve.response, dampingFraction: 1)
        case .success: return .spring(response: 0.34, dampingFraction: 0.78)
        case .failure: return .easeOut(duration: 0.16)
        case .listEdit: return .spring(response: 0.35, dampingFraction: 0.90)
        case .appearance: return .easeInOut(duration: 0.30)
        }
    }
}

private struct PrismReducedMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Options in the lab may add a reduction. The system setting always takes precedence.
    var prismReduceMotionOverride: Bool {
        get { self[PrismReducedMotionKey.self] }
        set { self[PrismReducedMotionKey.self] = newValue }
    }
}

enum PrismFeedback {
    case selection, confirmation, success, error

    @MainActor
    func play(enabled: Bool) {
        guard enabled else { return }
        switch self {
        case .selection: Haptics.selection()
        case .confirmation: Haptics.impact(.light)
        case .success: Haptics.success()
        case .error: Haptics.error()
        }
    }
}

extension AnyTransition {
    /// What was said goes before the next is there: two lines of words never lie over each other.
    static let handover = asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.24).delay(0.13)), removal: .opacity.animation(.easeOut(duration: 0.12)))
}

extension View {
    /// Words that others take the place of when `said` changes.
    func handsOver(_ said: some Hashable) -> some View { id(said).transition(.handover) }
}
