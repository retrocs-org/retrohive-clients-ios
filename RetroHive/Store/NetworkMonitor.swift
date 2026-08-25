import Foundation
import Network
import SwiftUI

/// Monitors device connectivity and exposes it as a reactive state value.
///
/// Uses `NWPathMonitor` to track whether the device has a viable network path.
/// The monitor runs on a background worker queue and publishes updates on the
/// main actor so views can react without dispatching themselves.
@MainActor
final class NetworkMonitor: ObservableObject {
    enum Status: String, Sendable {
        case available
        case unavailable
    }

    @Published private(set) var status: Status = .unavailable
    private let monitor: NWPathMonitor
    private let workerQueue = DispatchQueue(label: "NetworkMonitor.worker")

    init() {
        monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let new: Status = path.status == .satisfied ? .available : .unavailable
            Task { @MainActor in
                self?.status = new
            }
        }
        monitor.start(queue: workerQueue)
    }

    deinit {
        monitor.cancel()
    }

    static var `.isOffline`: Status { .unavailable }
}
