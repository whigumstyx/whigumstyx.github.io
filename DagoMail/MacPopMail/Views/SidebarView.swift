import SwiftUI

struct SidebarView: View {
    @Binding var selection: MailFolder
    let counts: [MailFolder: Int]
    var onDropMessage: (UUID, MailFolder) -> Bool
    @AppStorage(MailFontKind.chromeKey) private var chromeFontRaw = MailTypeface.system.rawValue

    private var chromeFont: Font {
        MailTypeface.stored(chromeFontRaw).font(size: 13)
    }

    var body: some View {
        List(selection: $selection) {
            Section("Mailboxes") {
                ForEach(MailFolder.allCases) { folder in
                    Label {
                        HStack {
                            Text(folder.rawValue)
                            Spacer()
                            if let count = counts[folder], count > 0 {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    } icon: {
                        Image(systemName: folder.systemImage)
                    }
                    .tag(folder)
                    .dropDestination(for: MailDragPayload.self) { payloads, _ in
                        guard let id = payloads.first?.messageID else { return false }
                        return onDropMessage(id, folder)
                    } isTargeted: { _ in }
                }
            }
        }
        .listStyle(.sidebar)
        .font(chromeFont)
        .navigationTitle("DagoMail")
    }
}
