import Speech
import AVFoundation

/// Speech recognition using Apple's Speech framework with streaming support.
/// Receives audio buffers from AudioRecorder, does not own its own AVAudioEngine.
final class SpeechRecognizerManager: NSObject {

    var onPartialResult: ((String) -> Void)?
    var onFinalResult: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isRecording = false
    private var currentLanguage: String
    private var finalResultText: String = ""
    private var hasDeliveredFinalResult = false

    override init() {
        currentLanguage = AppSettings.shared.language
        super.init()
    }

    func setLanguage(_ code: String) {
        currentLanguage = code
    }

    func startRecording() {
        guard !isRecording else { return }

        // Create speech recognizer for current language
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: currentLanguage))
        guard let recognizer = recognizer, recognizer.isAvailable else {
            onError?("Speech recognizer not available for language: \(currentLanguage)")
            return
        }
        self.speechRecognizer = recognizer

        // Request authorization
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch status {
                case .authorized:
                    self.beginRecording(with: recognizer)
                case .denied:
                    self.onError?("Speech recognition permission denied")
                case .restricted:
                    self.onError?("Speech recognition restricted on this device")
                case .notDetermined:
                    self.onError?("Speech recognition not yet authorized")
                @unknown default:
                    self.onError?("Unknown speech recognition status")
                }
            }
        }
    }

    private func beginRecording(with recognizer: SFSpeechRecognizer) {
        // Cancel any existing task
        recognitionTask?.cancel()
        recognitionTask = nil
        finalResultText = ""
        hasDeliveredFinalResult = false

        // Create recognition request
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognitionRequest = request

        // Start recognition task
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                let text = result.bestTranscription.formattedString
                self.finalResultText = text
                self.onPartialResult?(text)
            }

            if let error = error as? NSError {
                if error.code == 203 {
                    // "Retry" error — speech recognition stopped, typically normal
                    return
                }
                // On other errors, deliver what we have if not already delivered
                if !self.hasDeliveredFinalResult && !self.finalResultText.isEmpty {
                    self.hasDeliveredFinalResult = true
                    self.recognitionTask?.cancel()
                    self.recognitionTask = nil
                    self.onFinalResult?(self.finalResultText)
                } else {
                    self.onError?("Recognition error: \(error.localizedDescription)")
                }
            }

            if result?.isFinal == true && !self.hasDeliveredFinalResult {
                self.hasDeliveredFinalResult = true
                self.recognitionTask = nil
                self.onFinalResult?(self.finalResultText)
            }
        }

        isRecording = true
    }

    /// Called by AudioRecorder to feed audio buffers to the speech recognizer.
    func appendAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        recognitionRequest?.append(buffer)
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        // The recognition task will deliver the final result via the completion handler.
        // If no final result comes, deliver what we have after a short delay.
        let captured = finalResultText
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            // Only deliver if we haven't already delivered a final result
            // (prevents double-injection when the recognition task callback already fired)
            if !self.hasDeliveredFinalResult {
                self.hasDeliveredFinalResult = true
                self.recognitionTask?.cancel()
                self.recognitionTask = nil
                self.onFinalResult?(captured)
            }
        }
    }
}
