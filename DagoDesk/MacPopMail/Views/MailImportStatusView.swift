import SwiftUI

/// Shared progress and result for imports and exports.
struct MailImportStatusView: View {
    @ObservedObject var controller: TransferStatusController = .shared

    var body: some View {
        switch controller.phase {
        case .idle:
            EmptyView()
        case .running(let title, let detail, let fraction):
            bar {
                runningContent(title: title, detail: detail, fraction: fraction)
            }
        case .finished(let title, let detail, let isError):
            bar {
                finishedContent(title: title, detail: detail, isError: isError)
            }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            content()
        }
        .font(.system(size: 14))
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder
    private func runningContent(title: String, detail: String, fraction: Double?) -> some View {
        labels(title: title, detail: detail)
        Spacer(minLength: 8)
        progressMeter(fraction: fraction)
        if controller.canCancel {
            Button("Cancel") { controller.cancel() }
        }
    }

    @ViewBuilder
    private func progressMeter(fraction: Double?) -> some View {
        if let fraction {
            ProgressView(value: fraction)
                .frame(width: 160)
            Text(TransferStatusController.percent(fraction))
                .monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        } else {
            ProgressView()
                .progressViewStyle(.linear)
                .frame(width: 160)
        }
    }

    @ViewBuilder
    private func finishedContent(title: String, detail: String, isError: Bool) -> some View {
        Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .foregroundStyle(isError ? Color.red : Color.green)
            .font(.system(size: 18))
        labels(title: title, detail: detail)
        Spacer(minLength: 8)
        Button("OK") { controller.dismiss() }
    }

    private func labels(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .fontWeight(.semibold)
                .lineLimit(1)
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
    }
}
