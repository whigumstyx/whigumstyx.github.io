import AppKit
import SwiftUI

/// One button, menu, or picker that can be shown, hidden, or moved on a button bar.
struct ButtonBarEntry: Identifiable, Equatable {
    var id: String
    var title: String
    var group: Int = 0
}

/// Saved order and hidden buttons for each button bar.
@MainActor
final class ButtonBarLayout: ObservableObject {
    static let shared = ButtonBarLayout()

    @Published private var revision = 0

    func visibleIDs(bar: String, entries: [ButtonBarEntry]) -> [String] {
        _ = revision
        let hidden = hiddenIDs(bar: bar)
        return orderedIDs(bar: bar, entries: entries).filter { !hidden.contains($0) }
    }

    func orderedEntries(bar: String, entries: [ButtonBarEntry]) -> [ButtonBarEntry] {
        _ = revision
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return orderedIDs(bar: bar, entries: entries).compactMap { byID[$0] }
    }

    func isHidden(_ id: String, bar: String) -> Bool {
        _ = revision
        return hiddenIDs(bar: bar).contains(id)
    }

    func setHidden(_ hidden: Bool, id: String, bar: String) {
        var ids = hiddenIDs(bar: bar)
        if hidden {
            ids.insert(id)
        } else {
            ids.remove(id)
        }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: hiddenKey(bar))
        revision += 1
    }

    func move(id: String, by offset: Int, bar: String, entries: [ButtonBarEntry]) {
        var ids = orderedIDs(bar: bar, entries: entries)
        guard let index = ids.firstIndex(of: id) else { return }
        let next = index + offset
        guard ids.indices.contains(next) else { return }
        ids.swapAt(index, next)
        UserDefaults.standard.set(ids, forKey: orderKey(bar))
        revision += 1
    }

    /// Moves `id` to the place of `targetID`.
    func move(id: String, onto targetID: String, bar: String, entries: [ButtonBarEntry]) {
        guard id != targetID else { return }
        var ids = orderedIDs(bar: bar, entries: entries)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: targetID) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(to, ids.count))
        UserDefaults.standard.set(ids, forKey: orderKey(bar))
        revision += 1
    }

    static func dragPayload(bar: String, id: String) -> String {
        "dagodesk.buttonbar:\(bar):\(id)"
    }

    static func draggedID(from payload: String, bar: String) -> String? {
        let prefix = "dagodesk.buttonbar:\(bar):"
        guard payload.hasPrefix(prefix) else { return nil }
        let id = String(payload.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    func reset(bar: String) {
        UserDefaults.standard.removeObject(forKey: orderKey(bar))
        UserDefaults.standard.removeObject(forKey: hiddenKey(bar))
        revision += 1
    }

    private func orderedIDs(bar: String, entries: [ButtonBarEntry]) -> [String] {
        let defaults = entries.map(\.id)
        let known = Set(defaults)
        var ids = (UserDefaults.standard.stringArray(forKey: orderKey(bar)) ?? []).filter { known.contains($0) }
        for id in defaults where !ids.contains(id) {
            ids.append(id)
        }
        return ids
    }

    private func hiddenIDs(bar: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenKey(bar)) ?? [])
    }

    private func orderKey(_ bar: String) -> String { "dagodesk.buttonBar.\(bar).order" }
    private func hiddenKey(_ bar: String) -> String { "dagodesk.buttonBar.\(bar).hidden" }
}

/// Buttons on one bar, in the saved order, with hidden buttons left out.
struct ButtonBarItems<Content: View>: View {
    var bar: String
    var entries: [ButtonBarEntry]
    var spacing: CGFloat = 4
    var showsDividers = false
    @ViewBuilder var content: (String) -> Content

    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        let ids = layout.visibleIDs(bar: bar, entries: entries)
        HStack(spacing: spacing) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                if showsDividers, index > 0, group(of: id) != group(of: ids[index - 1]) {
                    Divider().frame(height: 22)
                }
                content(id)
                    .buttonBarDragReorder(bar: bar, id: id, entries: entries)
            }
        }
    }

    private func group(of id: String) -> Int {
        entries.first(where: { $0.id == id })?.group ?? 0
    }
}

/// Right-click a button bar to choose which buttons it shows and the order they appear in.
struct CustomizableButtonBarModifier: ViewModifier {
    var bar: String
    var title: String
    var entries: [ButtonBarEntry]

    @State private var showingCustomize = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Customize Buttons…") { showingCustomize = true }
                Button("Reset Buttons") { ButtonBarLayout.shared.reset(bar: bar) }
            }
            .sheet(isPresented: $showingCustomize) {
                ButtonBarCustomizeSheet(bar: bar, title: title, entries: entries)
            }
    }
}

extension View {
    func customizableButtonBar(_ bar: String, title: String, entries: [ButtonBarEntry]) -> some View {
        modifier(CustomizableButtonBarModifier(bar: bar, title: title, entries: entries))
    }
}

struct ButtonBarCustomizeSheet: View {
    var bar: String
    var title: String
    var entries: [ButtonBarEntry]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Customize \(title)")
                .font(.headline)
            Text("Turn a button off to hide it. Drag a button, or use the arrows, to change the order.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(layout.orderedEntries(bar: bar, entries: entries)) { entry in
                        HStack(spacing: 8) {
                            Toggle(entry.title, isOn: Binding(
                                get: { !layout.isHidden(entry.id, bar: bar) },
                                set: { layout.setHidden(!$0, id: entry.id, bar: bar) }
                            ))
                            Spacer(minLength: 8)
                            Button {
                                layout.move(id: entry.id, by: -1, bar: bar, entries: entries)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .help("Move up")
                            Button {
                                layout.move(id: entry.id, by: 1, bar: bar, entries: entries)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .help("Move down")
                        }
                        .buttonBarDragReorder(bar: bar, id: entry.id, entries: entries)
                    }
                }
            }
            .frame(minHeight: 220)
            HStack {
                Button("Reset Buttons") { layout.reset(bar: bar) }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 360, minHeight: 420)
    }
}

/// Drag a button on its bar, or in the customize list, to change the order.
private struct ButtonBarDragReorderModifier: ViewModifier {
    var bar: String
    var id: String
    var entries: [ButtonBarEntry]

    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrag {
                NSItemProvider(object: ButtonBarLayout.dragPayload(bar: bar, id: id) as NSString)
            }
            .onDrop(of: [.text], isTargeted: $targeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let payload = object as? String,
                          let dragged = ButtonBarLayout.draggedID(from: payload, bar: bar) else { return }
                    DispatchQueue.main.async {
                        ButtonBarLayout.shared.move(id: dragged, onto: id, bar: bar, entries: entries)
                    }
                }
                return true
            }
    }
}

extension View {
    func buttonBarDragReorder(bar: String, id: String, entries: [ButtonBarEntry]) -> some View {
        modifier(ButtonBarDragReorderModifier(bar: bar, id: id, entries: entries))
    }
}
