import SwiftUI

/// Shared Flag menu: colors + Clear Flag + Toggle Flag (Apple Mail style).
struct FlagMenuContent: View {
    let current: MessageFlagColor?
    var onSet: (MessageFlagColor?) -> Void
    var onToggle: () -> Void

    var body: some View {
        ForEach(MessageFlagColor.allCases) { color in
            Button {
                onSet(color)
            } label: {
                Label {
                    Text(color.title)
                } icon: {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(color.color)
                }
            }
        }

        Divider()

        Button("Clear Flag") {
            onSet(nil)
        }
        .disabled(current == nil)

        Button("Toggle Flag") {
            onToggle()
        }
    }
}
