import Foundation
import Network

/// Whether the device has a network path, for the offline states (Sources). Read-only: nothing
/// waits on it, downloads and refreshes still report their own errors.
@MainActor
final class Connectivity: ObservableObject {
    static let shared = Connectivity()

    @Published private(set) var isOffline = false

    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let offline = path.status != .satisfied
            Task { @MainActor in
                guard Connectivity.shared.isOffline != offline else { return }
                Connectivity.shared.isOffline = offline
            }
        }
        monitor.start(queue: DispatchQueue(label: "certsigner.connectivity", qos: .utility))
    }
}
