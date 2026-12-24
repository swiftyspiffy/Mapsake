// Short command dictation uses the system model exclusively. Audio is never saved or uploaded.
#if !os(tvOS) && !APPCLIP
import AVFoundation
import Speech
import Observation
import OSLog

@MainActor @Observable
final class RecordVoiceInput {
    private(set) var transcript = ""
    private(set) var completedTranscript = ""
    private(set) var completionID = UUID()
    private var endpointTask: Task<Void, Never>?
    private var finalTask: Task<Void, Never>?
    private var finishing = false
    #if BENCH && targetEnvironment(simulator)
    private var fixtureIndex = 0
    #endif
    private(set) var isListening = false
    private(set) var isStarting = false
    var error: String?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var sessionID = UUID()
    private var installedTap = false
    private var activeAudioSession = false
    private var startSound: AVAudioPlayer?

    func start(locale: Locale) async {
        stop()
        Log.feature("record.voice", "starting")
        let id = UUID(); sessionID = id
        isStarting = true; error = nil; transcript = ""; completedTranscript = ""; finishing = false
        defer { if sessionID == id { isStarting = false } }
        #if BENCH && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if UserDefaults.standard.bool(forKey: "benchUI"),
           let index = arguments.firstIndex(of: "-benchRecordVoiceTranscripts"), arguments.indices.contains(index + 1),
           let texts = try? JSONDecoder().decode([String].self, from: Data(arguments[index + 1].utf8)),
           texts.indices.contains(fixtureIndex) {
            let text = texts[fixtureIndex]; fixtureIndex += 1
            isStarting = false; isListening = true
            receive(text, final: false, id: id)
            return
        }
        #endif
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            Log.feature("record.voice", "blocked", detail: "on_device_language_unavailable")
            error = String(localized: "On-device voice input is unavailable for this language. Type your request instead.")
            return
        }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard sessionID == id, !Task.isCancelled else { return }
        guard permission == .authorized else {
            Log.feature("record.voice", "blocked", status: permission.rawValue, detail: "speech_permission")
            error = String(localized: "Allow speech recognition in system Settings to use voice input.")
            return
        }
        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        guard sessionID == id, !Task.isCancelled else { return }
        guard microphoneAllowed else {
            Log.feature("record.voice", "blocked", detail: "microphone_permission")
            error = String(localized: "Allow microphone access in system Settings to use voice input.")
            return
        }
        guard recognizer.isAvailable else {
            Log.feature("record.voice", "blocked", detail: "recognizer_unavailable")
            error = String(localized: "Voice input is currently unavailable. Type your request instead.")
            return
        }
        do {
            #if !targetEnvironment(macCatalyst)
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .measurement,
                                  options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try audio.setActive(true)
            activeAudioSession = true
            #endif
            // Finish the cue before installing the input tap so it cannot become dictation.
            if let url = Bundle.main.url(forResource: "RecordListening", withExtension: "wav"),
               let sound = try? AVAudioPlayer(contentsOf: url) {
                startSound = sound
                if sound.play() {
                    Log.feature("record.voice.cue", "played")
                    try await Task.sleep(for: .seconds(sound.duration + 0.04))
                } else { Log.feature("record.voice.cue", "failed", detail: "playback_unavailable") }
                guard sessionID == id, !Task.isCancelled else { return }
                startSound = nil
            } else { Log.feature("record.voice.cue", "failed", detail: "asset_unavailable") }
            let audioEngine = AVAudioEngine(); engine = audioEngine
            let bufferRequest = SFSpeechAudioBufferRecognitionRequest()
            bufferRequest.requiresOnDeviceRecognition = true
            bufferRequest.shouldReportPartialResults = true
            request = bufferRequest
            let node = audioEngine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw RecordAssistantError.unavailable(String(localized: "Voice input is currently unavailable. Type your request instead."))
            }
            node.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
                bufferRequest.append(buffer)
                let speaking = Self.hasVoiceEnergy(buffer)
                if speaking {
                    Task { @MainActor in
                        guard let self, self.sessionID == id, self.isListening, !self.finishing,
                              !self.transcript.isEmpty else { return }
                        self.scheduleEndpoint(id: id, seconds: 1.8)
                    }
                }
            }
            installedTap = true
            recognition = recognizer.recognitionTask(with: bufferRequest) { [weak self] result, failure in
                Task { @MainActor in
                    guard let self, self.sessionID == id else { return }
                    if let result { self.receive(result.bestTranscription.formattedString, final: result.isFinal, id: id) }
                    if let failure {
                        Log.feature("record.voice", "failed", error: failure)
                        if self.transcript.isEmpty {
                            self.error = String(localized: "Voice input could not finish. Type your request or try again.")
                        }
                        if self.finishing, !self.transcript.isEmpty { self.complete(id: id) }
                        else { self.stop() }
                    }
                }
            }
            try audioEngine.start()
            isListening = true
            scheduleEndpoint(id: id, seconds: 20)
            Log.feature("record.voice", "listening")
        } catch {
            guard sessionID == id else { return }
            stop()
            self.error = String(localized: "Voice input could not start. Type your request or try again.")
            Log.feature("record.voice.start", "failed", error: error)
        }
    }

    nonisolated private static func hasVoiceEnergy(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return false }
        let samples = channels.pointee
        var sum: Float = 0; var count = 0
        for index in stride(from: 0, to: Int(buffer.frameLength), by: 4) {
            let value = samples[index]; sum += value * value; count += 1
        }
        return count > 0 && sqrt(sum / Float(count)) > 0.008
    }

    private func receive(_ text: String, final: Bool, id: UUID) {
        guard sessionID == id, isListening else { return }
        if text != transcript {
            transcript = text
            if !finishing { scheduleEndpoint(id: id, seconds: 1.8) }
        }
        if final { complete(id: id) }
    }

    #if BENCH && targetEnvironment(simulator)
    /// Native regressions inject recognition events, then run the real endpoint/cancellation path.
    func testBegin() -> UUID {
        stop(); transcript = ""; completedTranscript = ""; error = nil
        sessionID = UUID(); isListening = true
        return sessionID
    }
    func testReceive(_ text: String, final: Bool = false, id: UUID) { receive(text, final: final, id: id) }
    #endif

    /// End audio and give the recognizer a short window to deliver its final words. Cancellation
    /// (dismissal, backgrounding, permission loss) uses stop and never emits a request.
    func finish() {
        guard isListening, !finishing else { return }
        Log.feature("record.voice.endpoint", "finishing")
        finishing = true; endpointTask?.cancel(); endpointTask = nil
        engine?.stop(); request?.endAudio()
        let id = sessionID
        finalTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            complete(id: id)
        }
    }

    private func scheduleEndpoint(id: UUID, seconds: Double) {
        endpointTask?.cancel()
        endpointTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard sessionID == id, isListening else { return }
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { stop() }
            else { finish() }
        }
    }

    private func complete(id: UUID) {
        guard sessionID == id, isListening else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        guard !text.isEmpty else { return }
        completedTranscript = text; completionID = UUID()
        Log.feature("record.voice", "completed")
    }

    func stop() {
        if isListening || isStarting { Log.feature("record.voice", "stopped") }
        sessionID = UUID()
        startSound?.stop(); startSound = nil
        endpointTask?.cancel(); finalTask?.cancel(); endpointTask = nil; finalTask = nil
        finishing = false
        if let engine {
            engine.stop()
            if installedTap { engine.inputNode.removeTap(onBus: 0) }
        }
        installedTap = false; engine = nil
        request?.endAudio(); recognition?.cancel()
        request = nil; recognition = nil
        #if !targetEnvironment(macCatalyst)
        if activeAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        activeAudioSession = false; isListening = false; isStarting = false
    }
}
#endif
