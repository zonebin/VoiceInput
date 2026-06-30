import AVFoundation
import Accelerate
import Speech

/// Audio recorder that captures microphone input and computes real-time RMS levels.
/// Also feeds audio buffers to the speech recognition request.
final class AudioRecorder {

    var onRMSUpdate: ((Float) -> Void)?
    var onAudioBuffer: ((AVAudioPCMBuffer) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    private var isRecording = false

    // RMS smoothing buffer
    private var smoothedRMS: Float = 0.0
    private let attackCoeff: Float = 0.4   // 40% attack
    private let releaseCoeff: Float = 0.15 // 15% release

    func start() {
        guard !isRecording else { return }
        isRecording = true

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        let format = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.processAudioBuffer(buffer)
            self?.onAudioBuffer?(buffer)
        }

        do {
            try engine.start()
            self.audioEngine = engine
            self.inputNode = inputNode
        } catch {
            print("[AudioRecorder] Failed to start: \(error)")
            isRecording = false
        }
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false

        if let inputNode = inputNode {
            inputNode.removeTap(onBus: 0)
        }
        audioEngine?.stop()
        audioEngine = nil
        inputNode = nil

        // Reset RMS
        smoothedRMS = 0.0
        onRMSUpdate?(0.0)
    }

    // MARK: - RMS Calculation

    private func processAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)

        // Compute RMS using Accelerate (vDSP)
        var rms: Float = 0.0
        var sumSq: Float = 0.0
        vDSP_svesq(channelData, 1, &sumSq, vDSP_Length(frameLength))
        rms = sqrt(sumSq / Float(frameLength))

        // Apply attack/release envelope smoothing
        // Normalize RMS (typical speech: 0.001 - 0.5)
        let normalizedRMS = min(rms * 3.0, 1.0) // Scale up for better visual

        if normalizedRMS > smoothedRMS {
            // Attack — fast response
            smoothedRMS = smoothedRMS * (1 - attackCoeff) + normalizedRMS * attackCoeff
        } else {
            // Release — slow decay
            smoothedRMS = smoothedRMS * (1 - releaseCoeff) + normalizedRMS * releaseCoeff
        }

        onRMSUpdate?(smoothedRMS)
    }
}
