import AVFoundation
import Speech
import SwiftUI

@MainActor
final class SpeechDictation: ObservableObject {
    @Published private(set) var recording = false
    @Published var failure: String?

    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var prefix = ""

    func toggle(currentText: String, onUpdate: @escaping (String) -> Void) {
        if recording {
            stop()
        } else {
            Task { await start(currentText: currentText, onUpdate: onUpdate) }
        }
    }

    func stop() {
        recording = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func start(currentText: String, onUpdate: @escaping (String) -> Void) async {
        failure = nil
        let auth = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard auth == .authorized else {
            failure = "Enable Speech Recognition in Settings to dictate."
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            failure = "Enable Microphone access in Settings to dictate."
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            failure = "Dictation is not available right now."
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            recognitionRequest.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                recognitionRequest.requiresOnDeviceRecognition = true
            }

            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            prefix = trimmed.isEmpty ? "" : trimmed + " "
            request = recognitionRequest

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                recognitionRequest.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            recording = true

            task = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.recording else { return }
                    if let result {
                        let spoken = result.bestTranscription.formattedString
                        if !spoken.isEmpty { onUpdate(self.prefix + spoken) }
                        if result.isFinal { self.stop() }
                    } else if let error {
                        self.failure = error.localizedDescription
                        self.stop()
                    }
                }
            }
        } catch {
            failure = error.localizedDescription
            stop()
        }
    }
}
