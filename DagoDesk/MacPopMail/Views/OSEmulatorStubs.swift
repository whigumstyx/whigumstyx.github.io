import SwiftUI

/// Placeholder until the Windows 3.1 emulator view lands on its own branch.
struct Windows31EmulatorView: View {
    var body: some View {
        OSEmulatorStubPage(name: "Windows 3.1")
    }
}

/// Placeholder until the Windows 98 emulator view lands on its own branch.
struct Windows98EmulatorView: View {
    var body: some View {
        OSEmulatorStubPage(name: "Windows 98")
    }
}

/// Placeholder until the Windows XP emulator view lands on its own branch.
struct WindowsXPEmulatorView: View {
    var body: some View {
        OSEmulatorStubPage(name: "Windows XP")
    }
}

/// Placeholder until the Ubuntu emulator view lands on its own branch.
struct UbuntuEmulatorView: View {
    var body: some View {
        OSEmulatorStubPage(name: "Linux")
    }
}

/// Shared stub layout: the OS name and a short loading line.
private struct OSEmulatorStubPage: View {
    let name: String

    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        VStack(spacing: 8) {
            Text(name)
                .font(.title)
                .foregroundStyle(Color.primary)
            Text("The emulator is loading.")
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.windowBackground)
    }
}
