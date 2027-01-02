import AVFoundation
import Speech
import SwiftUI

/// Pill-shaped note field. The note text is typed here, and the microphone fills the field by speech.
struct NoteComposerBar: View {
    @Binding var text: String
    var noteCount: Int = 0
    var onSubmit: () -> Void
    var onCancel: () -> Void

    @FocusState private var focused: Bool
    @StateObject private var dictation = NoteDictation()

    var body: some View {
        HStack(spacing: 10) {
            TextField("Add a note", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(Color.white)
                .focused($focused)
                .onSubmit(submitIfReady)
            Button {
                dictation.toggle { spoken in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    text = trimmed.isEmpty ? spoken : trimmed + " " + spoken
                }
            } label: {
                Image(systemName: dictation.isListening ? "mic.fill" : "mic")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white))
            }
            .buttonStyle(.plain)
            .help(dictation.isListening ? "Stop dictation" : "Dictate the note")
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color(white: 0.12))
        )
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if noteCount > 0 {
                Text("\(noteCount)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(red: 0.20, green: 0.45, blue: 0.95)))
                    .offset(x: 6, y: -8)
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
        .onDisappear { dictation.stop() }
        .onExitCommand(perform: onCancel)
    }

    private func submitIfReady() {
        dictation.stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onSubmit()
    }
}

/// Turns speech into note text.
final class NoteDictation: ObservableObject {
    @Published private(set) var isListening = false

    private let recognizer = SFSpeechRecognizer()
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false

    func toggle(onText: @escaping (String) -> Void) {
        if isListening {
            stop()
        } else {
            start(onText: onText)
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
        }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        setListening(false)
    }

    private func start(onText: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                guard granted else { return }
                DispatchQueue.main.async {
                    self?.beginListening(onText: onText)
                }
            }
        }
    }

    private func beginListening(onText: @escaping (String) -> Void) {
        stop()
        guard let recognizer, recognizer.isAvailable else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            return
        }
        setListening(true)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let spoken = result?.bestTranscription.formattedString ?? ""
            let finished = result?.isFinal == true || error != nil
            DispatchQueue.main.async {
                if result?.isFinal == true, !spoken.isEmpty {
                    onText(spoken)
                }
                if finished {
                    self?.stop()
                }
            }
        }
    }

    private func setListening(_ listening: Bool) {
        if Thread.isMainThread {
            isListening = listening
        } else {
            DispatchQueue.main.async { self.isListening = listening }
        }
    }
}

/// Notes saved beside a document that cannot store them itself.
enum DocumentNoteSidecar {
    static func url(beside file: URL) -> URL {
        file.appendingPathExtension("dagnotes")
    }

    static func save<T: Encodable>(_ value: T, beside file: URL) {
        let destination = url(beside: file)
        guard let data = try? JSONEncoder().encode(value) else { return }
        let folder = file.deletingLastPathComponent()
        let folderStarted = folder.startAccessingSecurityScopedResource()
        let started = destination.startAccessingSecurityScopedResource()
        try? data.write(to: destination, options: .atomic)
        if started { destination.stopAccessingSecurityScopedResource() }
        if folderStarted { folder.stopAccessingSecurityScopedResource() }
    }

    static func load<T: Decodable>(_ type: T.Type, beside file: URL) -> T? {
        let source = url(beside: file)
        let folder = file.deletingLastPathComponent()
        let folderStarted = folder.startAccessingSecurityScopedResource()
        let started = source.startAccessingSecurityScopedResource()
        defer {
            if started { source.stopAccessingSecurityScopedResource() }
            if folderStarted { folder.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: source) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// A note attached to a Word document.
struct WordDocumentNote: Identifiable, Codable, Equatable {
    var id: UUID
    var text: String
}
