import SwiftUI

/// A thin status bar that appears when the device has no network connection.
///
/// Positioned above the safe area so it rides on top of whatever screen is
/// active - a TabView, a sheet, or the sign-in flow. It fades in and out
/// rather than snapping, because a jarring bar makes the app feel broken
/// rather than politely saying "you are away from the network".
struct NetworkBanner: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        if monitor.status == .unavailable {
            ZStack {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.95))
                    .frame(height: 32)

                Text("No network connection")
                    .font(.caption2)
                    .foregroundStyle(.primary)
            }
            .ignoresSafeArea(.all, edges: .top)
            .transition(.opacity.combined(with: .slide))
            .accessibilityLabel("No network connection")
            .accessibilityHint("Data will not sync until connection is restored")
        }
    }
}
