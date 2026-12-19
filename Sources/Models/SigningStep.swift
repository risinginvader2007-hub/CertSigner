import Foundation

enum SigningStep: Int, CaseIterable, Identifiable {
    case unpacking, patching, signing, packaging

    var id: Int { rawValue }

    /// This step's share of the whole run. The worker reports in these and the instrument draws them,
    /// so what is lit is what was done.
    var range: ClosedRange<Double> {
        switch self {
        case .unpacking: return 0...0.30
        case .patching: return 0.30...0.40
        case .signing: return 0.40...0.85
        case .packaging: return 0.85...1
        }
    }

    /// Whether how far this step is can be known. Preparing is over in one go and the signer gives no measure.
    var isMeasured: Bool { self == .unpacking || self == .packaging }

    /// The whole run's progress when `share` (0…1) of this step is done.
    func progress(_ share: Double) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * min(1, max(0, share)) }

    /// How much of this step is done when the whole run is at `progress`.
    func share(of progress: Double) -> Double { min(1, max(0, (progress - range.lowerBound) / (range.upperBound - range.lowerBound))) }

    var title: String {
        switch self {
        case .unpacking: return "Unpacking"
        case .patching: return "Patching"
        case .signing: return "Signing"
        case .packaging: return "Packaging"
        }
    }

    var systemImage: String {
        switch self {
        case .unpacking: return "shippingbox"
        case .patching: return "slider.horizontal.3"
        case .signing: return "signature"
        case .packaging: return "archivebox"
        }
    }
}

struct LogLine: Identifiable, Equatable {
    let id = UUID()
    let date = Date()
    let text: String
    var isError: Bool = false
}
