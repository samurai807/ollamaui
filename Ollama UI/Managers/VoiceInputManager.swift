//
//  VoiceInputManager.swift
//  Ollama UI
//
//  Provides Manus-style voice capture with live transcription.
//

import Foundation
import AVFoundation
import Speech

@MainActor
final class VoiceInputManager: NSObject, ObservableObject {
    enum Mode {
        case idle
        case recording
        case finalizing
    }

    @Published private(set) var mode: Mode = .idle
    @Published var transcript: String = ""
    @Published var elapsed: TimeInterval = 0
    @Published var waveformLevels: [CGFloat] = Array(repeating: 0.1, count: 48)
    @Published var errorMessage: String?

    /// Callback when transcription completes with final text
    var onTranscriptComplete: ((String) -> Void)?

    var isActive: Bool {
        mode == .recording || mode == .finalizing
    }

    var formattedElapsed: String {
        let totalSeconds = Int(elapsed)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer()
    private var meterTimer: Timer?
    private var startDate: Date?

    func startRecording() {
        guard mode == .idle else { return }

        Task {
            do {
                try await requestPermissionsIfNeeded()
                try beginSession()
            } catch {
                handleError(error.localizedDescription)
            }
        }
    }

    func cancelRecording() {
        guard mode != .idle else { return }
        stopSession()
        transcript = ""
        mode = .idle
        recognitionTask?.cancel()
    }

    func finishRecording() {
        guard mode == .recording else { return }
        mode = .finalizing
        recognitionRequest?.endAudio()
        stopEngine()
    }

    private func requestPermissionsIfNeeded() async throws {
        let audioGranted = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission {
                continuation.resume(returning: $0)
            }
        }
        guard audioGranted else {
            throw VoiceInputError.microphoneDenied
        }

        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            throw VoiceInputError.speechDenied
        }
    }

    private func beginSession() throws {
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw VoiceInputError.recognizerUnavailable
        }

        transcript = ""
        elapsed = 0
        waveformLevels = Array(repeating: 0.1, count: waveformLevels.count)
        mode = .recording
        startDate = Date()

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            throw VoiceInputError.configurationFailed
        }
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = false

        installAudioTap()
        try audioEngine.start()

        recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self else { return }
            if let result {
                Task { @MainActor in
                    self.transcript = result.bestTranscription.formattedString
                }
            }
            if let error {
                Task { @MainActor in
                    self.handleError(error.localizedDescription)
                }
            }
            if let result, result.isFinal || error != nil {
                Task { @MainActor in
                    self.completeTranscription()
                }
            }
        }

        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startDate = self.startDate else { return }
                self.elapsed = Date().timeIntervalSince(startDate)
            }
        }
    }

    private func installAudioTap() {
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.recognitionRequest?.append(buffer)
            self.updateWaveform(with: buffer)
        }
    }

    private func updateWaveform(with buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?.pointee else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var rms: Float = 0
        let stride = max(frameLength / 256, 1)
        var currentIndex = 0
        var samples: Float = 0

        while currentIndex < frameLength {
            let sample = channelData[currentIndex]
            rms += sample * sample
            samples += 1
            currentIndex += stride
        }

        rms = sqrt(rms / max(samples, 1))
        let normalized = CGFloat(min(max(rms * 12, 0.05), 1.0))

        Task { @MainActor in
            waveformLevels.append(normalized)
            if waveformLevels.count > 64 {
                waveformLevels.removeFirst(waveformLevels.count - 64)
            }
        }
    }

    private func stopEngine() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        meterTimer?.invalidate()
        meterTimer = nil
        startDate = nil
    }

    private func stopSession() {
        stopEngine()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
    }

    private func completeTranscription() {
        let finalTranscript = transcript
        stopSession()
        mode = .idle

        // Notify callback if transcript is not empty
        if !finalTranscript.isEmpty {
            onTranscriptComplete?(finalTranscript)
        }
    }

    private func handleError(_ message: String) {
        stopSession()
        transcript = ""
        mode = .idle
        errorMessage = message
    }
}

enum VoiceInputError: LocalizedError {
    case microphoneDenied
    case speechDenied
    case recognizerUnavailable
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access is required for voice input."
        case .speechDenied:
            return "Speech recognition permission is required to transcribe audio."
        case .recognizerUnavailable:
            return "Speech recognition is currently unavailable. Please try again later."
        case .configurationFailed:
            return "Unable to start the voice session."
        }
    }
}
