import AVFoundation
import XCTest
@testable import DictadoApliArte

final class DictationEngineTests: XCTestCase {
    func testFreshAudioEngineIsCreatedPerRecordingSessionAcrossHardwareRateSwitch() throws {
        let format48k = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let format24k = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        var queue = [FakeAudioCaptureEngine(format: format48k), FakeAudioCaptureEngine(format: format24k)]
        var created: [FakeAudioCaptureEngine] = []

        let engine = DictationEngine(
            makeAudioEngine: {
                let next = queue.removeFirst()
                created.append(next)
                return next
            },
            hasMicrophonePermission: { true },
            makeWhisper: { Self.dummyWhisper() }
        )

        var recordedErrors: [Error] = []
        engine.onError = { recordedErrors.append($0) }

        // Session 1: 48 kHz input
        engine.startRecording()
        XCTAssertTrue(engine.isRecording)
        XCTAssertEqual(created.count, 1)
        let first = created[0]
        XCTAssertEqual(first.node.installTapCount, 1)
        XCTAssertNil(first.node.lastTapFormat, "installTap must pass nil format to avoid NSException on format mismatch")
        XCTAssertEqual(first.prepareCount, 1)
        XCTAssertEqual(first.startCount, 1)

        let buffer48k = try makeSineBuffer(format: format48k, frameCount: 256)
        first.node.emit(buffer48k)
        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertEqual(first.stopCount, 1)
        XCTAssertEqual(first.node.removeTapCount, 1)
        XCTAssertEqual(first.resetCount, 1)

        // Session 2: hardware switched to 24 kHz input
        engine.startRecording()
        XCTAssertTrue(engine.isRecording)
        XCTAssertEqual(created.count, 2)
        let second = created[1]
        XCTAssertTrue(first !== second, "Each recording session must allocate a fresh audio engine")
        XCTAssertEqual(second.node.installTapCount, 1)
        XCTAssertNil(second.node.lastTapFormat)
        XCTAssertEqual(second.startCount, 1)

        let buffer24k = try makeSineBuffer(format: format24k, frameCount: 256)
        second.node.emit(buffer24k)
        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertEqual(second.stopCount, 1)
        XCTAssertEqual(second.node.removeTapCount, 1)
        XCTAssertEqual(second.resetCount, 1)
        XCTAssertTrue(recordedErrors.isEmpty, "Unexpected errors: \(recordedErrors)")
    }

    func testStartFailureCleansUpFreshEngineAndAllowsNextSession() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let failingEngine = FakeAudioCaptureEngine(format: format)
        failingEngine.startError = EngineTestError.startFailed
        let healthyEngine = FakeAudioCaptureEngine(format: format)
        var queue = [failingEngine, healthyEngine]

        let engine = DictationEngine(
            makeAudioEngine: { queue.removeFirst() },
            hasMicrophonePermission: { true },
            makeWhisper: { Self.dummyWhisper() },
            maxStartRetries: 0
        )

        var lastError: Error?
        engine.onError = { lastError = $0 }

        engine.startRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertNotNil(lastError)
        XCTAssertEqual(failingEngine.stopCount, 1)
        XCTAssertEqual(failingEngine.node.removeTapCount, 1)
        XCTAssertEqual(failingEngine.resetCount, 1)

        lastError = nil
        engine.startRecording()
        XCTAssertTrue(engine.isRecording)
        XCTAssertNil(lastError)
        XCTAssertEqual(healthyEngine.startCount, 1)

        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertEqual(healthyEngine.stopCount, 1)
    }

    func testInvalidHardwareInputFormatFailsBeforeInstallingTap() {
        var zeroDesc = AudioStreamBasicDescription()
        let invalidFormat = AVAudioFormat(streamDescription: &zeroDesc)!
        let fakeEngine = FakeAudioCaptureEngine(format: invalidFormat)

        let engine = DictationEngine(
            makeAudioEngine: { fakeEngine },
            hasMicrophonePermission: { true },
            makeWhisper: { Self.dummyWhisper() }
        )

        var lastError: Error?
        engine.onError = { lastError = $0 }

        engine.startRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertEqual(fakeEngine.node.installTapCount, 0)
        XCTAssertEqual(fakeEngine.startCount, 0)
        if case LocalDictationError.noInput? = lastError {
            // Expected
        } else {
            XCTFail("Expected LocalDictationError.noInput, got \(String(describing: lastError))")
        }
    }

    func testAudioCaptureWriterLazilyAdoptsDeliveredBufferFormatAndIgnoresLateBuffersAfterClose() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DictationEngineTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("input.caf")
        let format24k = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let buffer = try makeSineBuffer(format: format24k, frameCount: 320)

        let writer = AudioCaptureWriter(url: fileURL)
        writer.append(buffer)
        let written = try writer.close()
        XCTAssertEqual(written, 320)

        // Late buffer after close must be safely ignored without re-creating or failing.
        writer.append(buffer)

        let audioFile = try AVAudioFile(forReading: fileURL)
        XCTAssertEqual(audioFile.fileFormat.sampleRate, 24_000)
        XCTAssertEqual(audioFile.fileFormat.channelCount, 1)
        XCTAssertEqual(audioFile.length, 320)
    }

    func testTransientStartFailureRetriesWithFreshEngineAndSucceeds() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let fail1 = FakeAudioCaptureEngine(format: format)
        fail1.startError = EngineTestError.startFailed
        let fail2 = FakeAudioCaptureEngine(format: format)
        fail2.startError = EngineTestError.startFailed
        let healthy = FakeAudioCaptureEngine(format: format)
        var queue = [fail1, fail2, healthy]

        let engine = DictationEngine(
            makeAudioEngine: { queue.removeFirst() },
            hasMicrophonePermission: { true },
            makeWhisper: { Self.dummyWhisper() },
            retryDelay: 0.01,
            maxStartRetries: 2
        )

        let started = expectation(description: "Recording starts after transient retries")
        var errors: [Error] = []
        engine.onError = { errors.append($0) }
        engine.onRecordingStateChanged = { isRecording in
            if isRecording { started.fulfill() }
        }

        engine.startRecording()
        wait(for: [started], timeout: 1.0)

        XCTAssertTrue(engine.isRecording)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(fail1.stopCount, 1)
        XCTAssertEqual(fail2.stopCount, 1)
        XCTAssertEqual(healthy.startCount, 1)

        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording)
    }

    func testConfigurationChangeMidRecordingRecoversWithFreshEngineAndCapturesAudio() throws {
        let format48k = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let format24k = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let initialEngine = FakeAudioCaptureEngine(format: format48k)
        let recoveredEngine = FakeAudioCaptureEngine(format: format24k)
        var queue = [initialEngine, recoveredEngine]
        let center = NotificationCenter()

        let engine = DictationEngine(
            makeAudioEngine: { queue.removeFirst() },
            hasMicrophonePermission: { true },
            makeWhisper: { Self.dummyWhisper() },
            notificationCenter: center,
            retryDelay: 0.01,
            maxStartRetries: 2
        )

        var audioLevels: [Float] = []
        let levelReceived = expectation(description: "Audio level received on recovered engine")
        engine.onAudioLevelChanged = { level in
            audioLevels.append(level)
            if audioLevels.count == 1 { levelReceived.fulfill() }
        }

        engine.startRecording()
        XCTAssertTrue(engine.isRecording)
        XCTAssertEqual(initialEngine.startCount, 1)
        XCTAssertTrue(initialEngine.isRunning)

        // Simulate CoreAudio stopping the engine during Bluetooth HFP switch and posting config change.
        initialEngine.isRunning = false
        center.post(name: .AVAudioEngineConfigurationChange, object: initialEngine)

        XCTAssertTrue(engine.isRecording, "Recording session must remain active during recovery")
        XCTAssertEqual(initialEngine.stopCount, 1)
        XCTAssertEqual(initialEngine.node.removeTapCount, 1)
        XCTAssertEqual(recoveredEngine.startCount, 1)
        XCTAssertTrue(recoveredEngine.isRunning)

        let buffer24k = try makeSineBuffer(format: format24k, frameCount: 256)
        recoveredEngine.node.emit(buffer24k)
        wait(for: [levelReceived], timeout: 1.0)
        XCTAssertFalse(audioLevels.isEmpty)

        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording)
        XCTAssertEqual(recoveredEngine.stopCount, 1)
    }

    private func makeSineBuffer(format: AVAudioFormat, frameCount: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        if let channel = buffer.floatChannelData?[0] {
            for i in 0..<Int(frameCount) {
                channel[i] = sin(Float(i) * 0.1) * 0.25
            }
        }
        return buffer
    }

    private static func dummyWhisper() -> LocalWhisper {
        LocalWhisper(
            executable: URL(fileURLWithPath: "/usr/bin/true"),
            model: URL(fileURLWithPath: "/tmp/dummy-model.bin")
        )
    }
}

private enum EngineTestError: Error {
    case startFailed
}

private final class FakeAudioCaptureNode: AudioCaptureNode {
    let hardwareFormat: AVAudioFormat
    private(set) var installTapCount = 0
    private(set) var removeTapCount = 0
    private(set) var lastTapFormat: AVAudioFormat?
    private var tapBlock: AVAudioNodeTapBlock?

    init(format: AVAudioFormat) {
        self.hardwareFormat = format
    }

    func inputFormat(forBus bus: AVAudioNodeBus) -> AVAudioFormat {
        hardwareFormat
    }

    func installTap(
        onBus bus: AVAudioNodeBus,
        bufferSize: AVAudioFrameCount,
        format: AVAudioFormat?,
        block: @escaping AVAudioNodeTapBlock
    ) {
        installTapCount += 1
        lastTapFormat = format
        tapBlock = block
    }

    func removeTap(onBus bus: AVAudioNodeBus) {
        removeTapCount += 1
        tapBlock = nil
    }

    func emit(_ buffer: AVAudioPCMBuffer) {
        tapBlock?(buffer, AVAudioTime(hostTime: 0))
    }
}

private final class FakeAudioCaptureEngine: AudioCaptureEngine {
    let node: FakeAudioCaptureNode
    var captureInputNode: any AudioCaptureNode { node }
    var configurationChangeObject: AnyObject? { self }
    var isRunning = false
    var startError: Error?

    private(set) var prepareCount = 0
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var resetCount = 0

    init(format: AVAudioFormat) {
        self.node = FakeAudioCaptureNode(format: format)
    }

    func prepare() {
        prepareCount += 1
    }

    func start() throws {
        startCount += 1
        if let startError { throw startError }
        isRunning = true
    }

    func stop() {
        stopCount += 1
        isRunning = false
    }

    func reset() {
        resetCount += 1
        isRunning = false
    }
}
