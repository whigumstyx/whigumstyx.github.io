import AppKit
import Foundation

/// Import mail from other apps: Apple Mail `.mbox` exports, mbox files, `.eml`, and `.emlx`.
@MainActor
final class MailImportController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(title: String, detail: String, fraction: Double?)
        case finished(title: String, detail: String, isError: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    private var cancellation: MailImportReader.Cancellation?
    private var choosing = false

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    func dismiss() {
        guard !isRunning else { return }
        phase = .idle
        TransferStatusController.shared.dismiss()
    }

    func cancel() {
        cancellation?.cancel()
        if case .running(_, let detail, let fraction) = phase {
            setPhase(.running(title: "Stopping import…", detail: detail, fraction: fraction), cancel: { [weak self] in
                self?.cancel()
            })
        }
    }

    private func setPhase(_ next: Phase, cancel: (() -> Void)? = nil) {
        phase = next
        let status = TransferStatusController.shared
        switch next {
        case .idle:
            status.dismiss()
        case .running(let title, let detail, let fraction):
            if status.isRunning {
                status.show(title: title, detail: detail, fraction: fraction)
            } else {
                status.begin(title: title, detail: detail, fraction: fraction, cancel: cancel)
            }
        case .finished(let title, let detail, let isError):
            status.finish(title: title, detail: detail, isError: isError)
        }
    }

    /// Asks for mailboxes, imports them in the background, and opens the first imported mailbox.
    func start(store: MailStore) async {
        guard !isRunning, !choosing else { return }
        store.loadIfNeeded()
        choosing = true
        let urls = Self.chooseMailboxes()
        choosing = false
        guard !urls.isEmpty else { return }

        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        let token = MailImportReader.Cancellation()
        cancellation = token
        defer { cancellation = nil }
        setPhase(.running(title: "Importing mail…", detail: "Looking for messages", fraction: nil), cancel: { [weak self] in
            self?.cancel()
        })

        let known = store.importedIdentities()
        let controller = self
        let output = await Task.detached(priority: .userInitiated) {
            MailImportReader.read(urls, known: known, cancellation: token) { progress in
                Task { @MainActor in controller.show(progress, token: token) }
            }
        }.value

        if output.cancelled || token.isCancelled {
            setPhase(.finished(title: "Import cancelled", detail: "No messages were imported.", isError: false))
            return
        }
        guard !output.mailboxes.isEmpty else {
            let chosen = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "the selected items"
            let fallback = "No messages were found in \(chosen). Choose an Apple Mail .mbox export, an mbox file, or a folder of .eml or .emlx messages."
            setPhase(.finished(
                title: "Couldn’t import mail",
                detail: output.problems.first ?? fallback,
                isError: true
            ))
            return
        }

        cancellation = nil
        setPhase(.running(title: "Saving imported mail…", detail: "", fraction: nil))
        do {
            let commit = try await store.commitImport(output.mailboxes)
            rememberSenders(of: commit.imported)
            let updated = Set(commit.imported.map(\.folder))
            if let first = commit.folders.first(where: { updated.contains($0.asFolder) })
                ?? commit.folders.first(where: { store.hasMessages(in: $0.asFolder) })
                ?? commit.folders.first {
                store.selectedFolder = first.asFolder
                if let newest = store.messages(in: first.asFolder).first?.id {
                    store.selectMessages([newest], focusing: newest)
                }
            }
            showResult(commit, output: output)
        } catch {
            setPhase(.finished(
                title: "Couldn’t save imported mail",
                detail: error.localizedDescription,
                isError: true
            ))
        }
    }

    private func show(_ progress: MailImportReader.Progress, token: MailImportReader.Cancellation) {
        guard cancellation === token, !token.isCancelled, !progress.mailbox.isEmpty else { return }
        setPhase(.running(
            title: "Importing \(progress.mailbox)…",
            detail: Self.count(progress.messages, "message"),
            fraction: progress.fraction
        ), cancel: { [weak self] in
            self?.cancel()
        })
    }

    private func showResult(_ commit: MailStore.ImportCommit, output: MailImportReader.Output) {
        let names = commit.folders.map(\.name)
        let place = names.count == 1 ? "“\(names[0])”" : "\(names.count) folders"
        let imported = commit.imported.count
        let title = imported > 0
            ? "Imported \(Self.count(imported, "message")) into \(place)"
            : "\(place) \(names.count == 1 ? "is" : "are") already imported"
        var details: [String] = []
        if commit.duplicates > 0 {
            details.append("Skipped \(Self.count(commit.duplicates, "duplicate")).")
        }
        if let problem = output.problems.first {
            details.append(problem)
            if output.unreadable > 1 {
                details.append("\(output.unreadable) files couldn’t be read.")
            }
        }
        if details.isEmpty {
            details.append(names.count == 1 ? "It’s in Folders in the sidebar." : "They’re in Folders in the sidebar.")
        }
        setPhase(.finished(title: title, detail: details.joined(separator: " "), isError: false))
    }

    private func rememberSenders(of messages: [MailMessage]) {
        var seen = Set<String>()
        let unique = messages.filter { seen.insert($0.from.lowercased() + "|" + $0.replyTo.lowercased()).inserted }
        SavedAddressStore.shared.rememberSenders(from: unique)
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted()) \(noun)\(value == 1 ? "" : "s")"
    }

    private static func chooseMailboxes() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.canCreateDirectories = false
        panel.prompt = "Import"
        panel.title = "Import Messages"
        panel.message = "Choose .mbox mailboxes, .eml or .emlx messages, or a folder that holds them."
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }
}
