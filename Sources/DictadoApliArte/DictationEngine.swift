import Foundation
import AVFoundation
import OSLog

protocol AudioCaptureNode: AnyObject {
    func inputFormat(forBus bus: AVAudioNodeBus) -> AVAudioFormat
    func installTap(
        onBus bus: AVAudioNodeBus,
        bufferSize: AVAudioFrameCount,
        format: AVAudioFormat?,
        block: @escaping AVAudioNodeTapBlock
    )
    func removeTap(onBus bus: AVAudioNodeBus)
}

protocol AudioCaptureEngine: AnyObject {
    var captureInputNode: any AudioCaptureNode { get }
    var isRunning: Bool { get }
    var configurationChangeObject: AnyObject? { get }
    func prepare()
    func start() throws
    func stop()
    func reset()
}

extension AVAudioInputNode: AudioCaptureNode {}

extension AVAudioEngine: AudioCaptureEngine {
    var captureInputNode: any AudioCaptureNode { inputNode }
    var configurationChangeObject: AnyObject? { self }
}

/// The app drives this state on the main queue. Audio file access is serialized with the tap.
public final class DictationEngine: NSObject {
    public static let shared = DictationEngine()

    private static let logger = Logger(subsystem: "com.apliarte.dictado", category: "dictation")

    public var isRecording: Bool { capture != nil }
    public private(set) var isProcessing = false
    public var onRecordingStateChanged: ((Bool) -> Void)?
    public var onProcessingStateChanged: ((Bool) -> Void)?
    public var onTextRecognized: ((String) -> Void)?
    public var onAudioLevelChanged: ((Float) -> Void)?
    public var onError: ((Error) -> Void)?

    private final class Capture {
        var engine: any AudioCaptureEngine
        var input: any AudioCaptureNode
        let directory: URL
        let recording: URL
        let writer: AudioCaptureWriter
        let whisper: LocalWhisper
        let language: String
        var isRecovering = false

        init(
            engine: any AudioCaptureEngine,
            input: any AudioCaptureNode,
            directory: URL,
            recording: URL,
            writer: AudioCaptureWriter,
            whisper: LocalWhisper,
            language: String
        ) {
            self.engine = engine
            self.input = input
            self.directory = directory
            self.recording = recording
            self.writer = writer
            self.whisper = whisper
            self.language = language
        }
    }

    private let makeAudioEngine: () -> any AudioCaptureEngine
    private let hasMicrophonePermission: () -> Bool
    private let makeWhisper: () throws -> LocalWhisper
    private let notificationCenter: NotificationCenter
    private let retryDelay: TimeInterval
    private let maxStartRetries: Int
    private let worker = DispatchQueue(label: "DictadoApliArte.LocalWhisper", qos: .userInitiated)
    private var capture: Capture?
    private var pendingStartToken: UUID?
    private var pendingStartDirectory: URL?
    private var configObserver: NSObjectProtocol?
    private var discardResult = false
    private let localeDefaultsKey = "DictadoApliArte.LocaleIdentifier"

    public override convenience init() {
        self.init(
            makeAudioEngine: { AVAudioEngine() },
            hasMicrophonePermission: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized },
            makeWhisper: {
                let paths = WhisperPaths()
                return try LocalWhisper(executable: paths.executable(), model: paths.model())
            },
            notificationCenter: .default,
            retryDelay: 0.2,
            maxStartRetries: 2
        )
    }

    init(
        makeAudioEngine: @escaping () -> any AudioCaptureEngine,
        hasMicrophonePermission: @escaping () -> Bool,
        makeWhisper: @escaping () throws -> LocalWhisper,
        notificationCenter: NotificationCenter = .default,
        retryDelay: TimeInterval = 0.2,
        maxStartRetries: Int = 2
    ) {
        self.makeAudioEngine = makeAudioEngine
        self.hasMicrophonePermission = hasMicrophonePermission
        self.makeWhisper = makeWhisper
        self.notificationCenter = notificationCenter
        self.retryDelay = retryDelay
        self.maxStartRetries = maxStartRetries
        super.init()
    }

    public private(set) lazy var currentLocaleIdentifier =
        UserDefaults.standard.string(forKey: localeDefaultsKey) ?? "es-ES"

    public func setLocale(_ identifier: String) {
        currentLocaleIdentifier = identifier
        UserDefaults.standard.set(identifier, forKey: localeDefaultsKey)
    }

    public func requestPermissionsIfNeeded() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    public func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    public func startRecording(after settleDelay: TimeInterval = 0) {
        guard !isRecording, !isProcessing, pendingStartToken == nil else { return }
        guard hasMicrophonePermission() else {
            Self.logger.warning("Microphone permission not authorized; aborting startRecording")
            requestPermissionsIfNeeded()
            onError?(LocalDictationError.microphonePermission)
            return
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DictadoApliArte-" + UUID().uuidString, isDirectory: true)
        do {
            let whisper = try makeWhisper()
            let language = try LocalWhisper.language(for: currentLocaleIdentifier)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            let recording = directory.appendingPathComponent("input.caf")
            let writer = AudioCaptureWriter(url: recording)
            let token = UUID()
            pendingStartToken = token
            pendingStartDirectory = directory

            let begin: () -> Void = { [weak self] in
                self?.attemptStartEngine(
                    attempt: 0,
                    token: token,
                    directory: directory,
                    recording: recording,
                    writer: writer,
                    whisper: whisper,
                    language: language
                )
            }
            if settleDelay > 0 {
                Self.logger.info("Delaying audio capture start by \(Int(settleDelay * 1000)) ms to let speech audio settle")
                DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay, execute: begin)
            } else {
                begin()
            }
        } catch {
            Self.logger.error("Dictation preflight failed: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: directory)
            onError?(error)
        }
    }

    private func attemptStartEngine(
        attempt: Int,
        token: UUID,
        directory: URL,
        recording: URL,
        writer: AudioCaptureWriter,
        whisper: LocalWhisper,
        language: String
    ) {
        guard pendingStartToken == token else {
            _ = try? writer.close()
            try? FileManager.default.removeItem(at: directory)
            return
        }

        do {
            let (audioEngine, input, format) = try startFreshEngine(writer: writer)
            pendingStartToken = nil
            pendingStartDirectory = nil
            let newCapture = Capture(
                engine: audioEngine,
                input: input,
                directory: directory,
                recording: recording,
                writer: writer,
                whisper: whisper,
                language: language
            )
            capture = newCapture
            observeConfigurationChange(for: newCapture)
            Self.logger.info("Recording started (attempt \(attempt + 1), \(format.sampleRate) Hz, \(format.channelCount) ch)")
            onRecordingStateChanged?(true)
        } catch {
            Self.logger.error("Audio engine start failed on attempt \(attempt + 1)/\(self.maxStartRetries + 1): \(error.localizedDescription, privacy: .public)")
            if attempt < maxStartRetries, Self.isRetryableStartError(error) {
                DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) { [weak self] in
                    self?.attemptStartEngine(
                        attempt: attempt + 1,
                        token: token,
                        directory: directory,
                        recording: recording,
                        writer: writer,
                        whisper: whisper,
                        language: language
                    )
                }
            } else {
                pendingStartToken = nil
                pendingStartDirectory = nil
                _ = try? writer.close()
                try? FileManager.default.removeItem(at: directory)
                onError?(error)
            }
        }
    }

    private func startFreshEngine(writer: AudioCaptureWriter) throws -> (any AudioCaptureEngine, any AudioCaptureNode, AVAudioFormat) {
        let audioEngine = makeAudioEngine()
        let input = audioEngine.captureInputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw LocalDictationError.noInput
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            writer.append(buffer)
            let count = min(Int(buffer.frameLength), 512)
            guard count > 0, let samples = buffer.floatChannelData?[0] else { return }
            let stride = buffer.stride
            var squares: Float = 0
            for index in 0..<count {
                let sample = samples[index * stride]
                squares += sample * sample
            }
            let level = min(sqrt(squares / Float(count)) * 10, 1)
            DispatchQueue.main.async { [weak self] in
                guard self?.capture?.writer === writer else { return }
                self?.onAudioLevelChanged?(level)
            }
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            audioEngine.stop()
            input.removeTap(onBus: 0)
            audioEngine.reset()
            throw error
        }
        return (audioEngine, input, format)
    }

    private func observeConfigurationChange(for activeCapture: Capture) {
        removeConfigurationObserver()
        guard let targetObject = activeCapture.engine.configurationChangeObject else { return }
        configObserver = notificationCenter.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: targetObject,
            queue: .main
        ) { [weak self, weak activeCapture] _ in
            guard let self, let activeCapture else { return }
            self.handleConfigurationChange(for: activeCapture)
        }
    }

    private func removeConfigurationObserver() {
        if let observer = configObserver {
            notificationCenter.removeObserver(observer)
            configObserver = nil
        }
    }

    private func handleConfigurationChange(for activeCapture: Capture) {
        guard capture === activeCapture, !activeCapture.isRecovering else { return }
        guard !activeCapture.engine.isRunning else { return }

        Self.logger.warning("AVAudioEngine stopped after hardware configuration change while recording; rebuilding fresh engine")
        activeCapture.isRecovering = true
        removeConfigurationObserver()
        activeCapture.engine.stop()
        activeCapture.input.removeTap(onBus: 0)
        activeCapture.engine.reset()
        attemptRecoverEngine(attempt: 0, for: activeCapture)
    }

    private func attemptRecoverEngine(attempt: Int, for activeCapture: Capture) {
        guard capture === activeCapture else { return }
        do {
            let (newEngine, newInput, format) = try startFreshEngine(writer: activeCapture.writer)
            activeCapture.engine = newEngine
            activeCapture.input = newInput
            activeCapture.isRecovering = false
            observeConfigurationChange(for: activeCapture)
            Self.logger.info("Recovered recording on fresh audio engine (attempt \(attempt + 1), \(format.sampleRate) Hz, \(format.channelCount) ch)")
        } catch {
            Self.logger.error("Audio engine recovery failed on attempt \(attempt + 1)/\(self.maxStartRetries + 1): \(error.localizedDescription, privacy: .public)")
            if attempt < maxStartRetries {
                DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) { [weak self, weak activeCapture] in
                    guard let self, let activeCapture else { return }
                    self.attemptRecoverEngine(attempt: attempt + 1, for: activeCapture)
                }
            } else {
                activeCapture.isRecovering = false
            }
        }
    }

    private static func isRetryableStartError(_ error: Error) -> Bool {
        if case LocalDictationError.noInput = error { return false }
        return true
    }

    public func stopRecording() {
        if pendingStartToken != nil {
            cancelPendingStart()
            return
        }
        guard let capture = detachCapture() else { return }
        do {
            let frames = try capture.writer.close()
            guard frames > 0 else {
                Self.logger.error("Recording stopped with 0 captured audio frames")
                throw LocalDictationError.noAudio
            }
            Self.logger.info("Recording stopped with \(frames) audio frames; dispatching local transcription")
        } catch {
            Self.logger.error("Audio capture close failed: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: capture.directory)
            onError?(error)
            return
        }
        isProcessing = true
        discardResult = false
        onProcessingStateChanged?(true)
        worker.async { [weak self] in
            let result = Result {
                try capture.whisper.transcribe(recording: capture.recording, language: capture.language)
            }
            try? FileManager.default.removeItem(at: capture.directory)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isProcessing = false
                self.onProcessingStateChanged?(false)
                guard !self.discardResult else { return }
                switch result {
                case .success(let text): self.onTextRecognized?(text)
                case .failure(let error):
                    Self.logger.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                    self.onError?(error)
                }
            }
        }
    }

    public func cancelRecording() {
        if pendingStartToken != nil {
            cancelPendingStart()
        }
        if isProcessing { discardResult = true }
        guard let capture = detachCapture() else { return }
        _ = try? capture.writer.close()
        try? FileManager.default.removeItem(at: capture.directory)
    }

    private func cancelPendingStart() {
        pendingStartToken = nil
        if let dir = pendingStartDirectory {
            pendingStartDirectory = nil
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func detachCapture() -> Capture? {
        guard let capture else { return nil }
        removeConfigurationObserver()
        capture.engine.stop()
        capture.input.removeTap(onBus: 0)
        capture.engine.reset()
        self.capture = nil
        onRecordingStateChanged?(false)
        return capture
    }
}

final class AudioCaptureWriter {
    private let lock = NSLock()
    private let url: URL
    private var file: AVAudioFile?
    private var failure: Error?
    private var framesWritten: AVAudioFramePosition = 0
    private var isClosed = false

    init(url: URL) {
        self.url = url
    }

    init(url: URL, format: AVAudioFormat) throws {
        self.url = url
        file = try Self.makeFile(at: url, format: format)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, failure == nil else { return }
        do {
            let outputFile: AVAudioFile
            if let existing = file {
                outputFile = existing
            } else {
                outputFile = try Self.makeFile(at: url, format: buffer.format)
                file = outputFile
            }
            try outputFile.write(from: buffer)
            framesWritten += AVAudioFramePosition(buffer.frameLength)
        } catch { failure = error }
    }

    func close() throws -> AVAudioFramePosition {
        lock.lock()
        defer { lock.unlock() }
        isClosed = true
        file = nil
        if let failure { throw failure }
        return framesWritten
    }

    private static func makeFile(at url: URL, format: AVAudioFormat) throws -> AVAudioFile {
        // The input buffer may be planar; CAF stores interleaved PCM on disk.
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        return try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
    }
}
