import AVFoundation
import Foundation

/// Shared progress for imports and exports across DagoDesk.
@MainActor
final class TransferStatusController: ObservableObject {
    static let shared = TransferStatusController()

    enum Phase: Equatable {
        case idle
        case running(title: String, detail: String, fraction: Double?)
        case finished(title: String, detail: String, isError: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    private var cancelHandler: (() -> Void)?
    private(set) var token = UUID()

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var canCancel: Bool { cancelHandler != nil && isRunning }

    @discardableResult
    func begin(
        title: String,
        detail: String = "",
        fraction: Double? = nil,
        cancel: (() -> Void)? = nil
    ) -> UUID {
        token = UUID()
        cancelHandler = cancel
        phase = .running(title: title, detail: detail, fraction: Self.clamp(fraction))
        return token
    }

    func show(title: String, detail: String = "", fraction: Double? = nil) {
        guard isRunning else { return }
        phase = .running(title: title, detail: detail, fraction: Self.clamp(fraction))
    }

    func update(token id: UUID, title: String, detail: String = "", fraction: Double? = nil) {
        guard token == id, isRunning else { return }
        show(title: title, detail: detail, fraction: fraction)
    }

    func finish(title: String, detail: String, isError: Bool) {
        cancelHandler = nil
        phase = .finished(title: title, detail: detail, isError: isError)
    }

    func finish(token id: UUID, title: String, detail: String, isError: Bool) {
        guard token == id else { return }
        finish(title: title, detail: detail, isError: isError)
    }

    func dismiss() {
        guard !isRunning else { return }
        phase = .idle
    }

    func cancel() {
        cancelHandler?()
        if case .running(_, let detail, let fraction) = phase {
            phase = .running(title: "Stopping…", detail: detail, fraction: fraction)
        }
    }

    /// Multi-file and folder imports always show the bar. A single fast file can skip it.
    static func showsImport(fileCount: Int, isFolder: Bool = false, noticeable: Bool = false) -> Bool {
        noticeable || isFolder || fileCount > 1
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted()) \(noun)\(value == 1 ? "" : "s")"
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int(((clamp(fraction) ?? 0) * 100).rounded()))%"
    }

    static func fraction(done: Int, total: Int) -> Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }

    private static func clamp(_ fraction: Double?) -> Double? {
        guard let fraction else { return nil }
        return min(1, max(0, fraction))
    }
}

/// Reports AVFoundation export progress on the shared status bar while an export runs.
enum TransferExportProgress {
    static func poll(_ export: AVAssetExportSession, title: String, detail: String) -> Task<Void, Never> {
        let box = TransferExportBox(export)
        return Task { @MainActor in
            while !Task.isCancelled {
                let value = Double(box.session.progress)
                TransferStatusController.shared.show(
                    title: title,
                    detail: detail,
                    fraction: value > 0 ? value : nil
                )
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }
}

private final class TransferExportBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
}

/// Short wrappers so import and export call sites stay small.
@MainActor
enum TransferStatus {
    @discardableResult
    static func beginImport(
        title: String,
        detail: String = "",
        fraction: Double? = nil,
        cancel: (() -> Void)? = nil
    ) -> UUID {
        TransferStatusController.shared.begin(title: title, detail: detail, fraction: fraction, cancel: cancel)
    }

    @discardableResult
    static func beginExport(
        title: String,
        detail: String = "",
        fraction: Double? = nil,
        cancel: (() -> Void)? = nil
    ) -> UUID {
        TransferStatusController.shared.begin(title: title, detail: detail, fraction: fraction, cancel: cancel)
    }

    static func step(title: String, detail: String = "", done: Int, total: Int) {
        TransferStatusController.shared.show(
            title: title,
            detail: detail,
            fraction: TransferStatusController.fraction(done: done, total: total)
        )
    }

    static func succeed(_ title: String, detail: String = "") {
        TransferStatusController.shared.finish(title: title, detail: detail, isError: false)
    }

    static func fail(_ title: String, detail: String) {
        TransferStatusController.shared.finish(title: title, detail: detail, isError: true)
    }

    /// Runs `work` while the shared bar is showing. `work` updates the bar as it goes.
    static func runExport(title: String, detail: String = "", work: () -> Bool) -> Bool {
        beginExport(title: title, detail: detail, fraction: nil)
        let ok = work()
        if ok {
            succeed(title.replacingOccurrences(of: "…", with: ""), detail: detail.isEmpty ? "Finished." : detail)
        } else {
            fail("Couldn’t export", detail: detail.isEmpty ? title : detail)
        }
        return ok
    }
}
