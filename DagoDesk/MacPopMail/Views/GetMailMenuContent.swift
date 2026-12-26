import SwiftUI

/// Get Mail schedule menu: interval picker with a native macOS checkmark on the current choice.
/// Persist key `dagomail.mailCheckIntervalMinutes` — `0` means manually only.
struct GetMailMenuContent: View {
    @AppStorage(Self.storageKey) private var intervalMinutes = 0

    /// Optional leading action (when the host `Menu` has no `primaryAction`).
    var onGetMail: (() -> Void)? = nil

    static let storageKey = "dagomail.mailCheckIntervalMinutes"

    /// Manually (0) plus every 5 minutes through 60.
    static let intervalOptions: [Int] = [0] + Array(stride(from: 5, through: 60, by: 5))

    var body: some View {
        if let onGetMail {
            Button("Get New Mail", action: onGetMail)
            Divider()
        }

        Picker(selection: $intervalMinutes) {
            ForEach(Self.intervalOptions, id: \.self) { minutes in
                Text(Self.title(for: minutes)).tag(minutes)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    static func title(for minutes: Int) -> String {
        if minutes <= 0 { return "Manually" }
        if minutes == 60 { return "Every Hour" }
        if minutes == 1 { return "Every Minute" }
        return "Every \(minutes) Minutes"
    }
}
