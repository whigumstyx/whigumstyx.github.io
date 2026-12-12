import SwiftUI

struct SidebarView: View {
    @Binding var selection: MailFolder
    let counts: [MailFolder: Int]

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
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Mac POP Mail")
    }
}
