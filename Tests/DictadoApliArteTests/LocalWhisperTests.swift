import AVFoundation
import XCTest
@testable import DictadoApliArte

final class LocalWhisperTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }
    func testLocaleMapping() throws {
        XCTAssertEqual(try LocalWhisper.language(for: "es-ES"), "es")
        XCTAssertEqual(try LocalWhisper.language(for: "ES_mx"), "es")
        XCTAssertEqual(try LocalWhisper.language(for: "en-US"), "en")
        XCTAssertThrowsError(try LocalWhisper.language(for: "fr-FR"))
    }

    func testModelDiscoveryAndExplicitOverride() throws {
        try withDirectory { directory in
            let defaults = try TestUserDefaults.makeSuite(prefix: "DictadoApliArteTests.LocalWhisper", tracking: &temporarySuites)
            var paths = WhisperPaths(environment: [:], defaults: defaults, home: directory)
            try FileManager.default.createDirectory(at: paths.modelsDirectory, withIntermediateDirectories: true)
            let standard = paths.modelsDirectory.appendingPathComponent("ggml-small.bin")
            let custom = directory.appendingPathComponent("other multilingual.bin")
            try Data([1]).write(to: standard)
            try Data([2]).write(to: custom)
            XCTAssertEqual(try paths.model(), standard)
            defaults.set(custom.path, forKey: WhisperPaths.modelPreference)
            XCTAssertEqual(try paths.model(), custom)
            paths.environment["DICTADO_WHISPER_MODEL"] = standard.path
            XCTAssertEqual(try paths.model(), standard)
            paths.environment["DICTADO_WHISPER_MODEL"] = directory.appendingPathComponent("missing.bin").path
            XCTAssertThrowsError(try paths.model())
            let english = directory.appendingPathComponent("ggml-small.en-q5_1.bin")
            try Data([3]).write(to: english)
            XCTAssertFalse(WhisperPaths.isModelFile(english))
        }
    }

    func testConvertsCaptureAndRetriesFailedGPUProcessWithoutUsingStdout() throws {
        try withFixture(script: """
            #!/bin/sh
            [ "$1" = "-m" ] && [ -f "$2" ] &&
            [ "$3" = "-f" ] && [ "$5" = "-l" ] && [ "$6" = "es" ] &&
            [ "$7" = "-otxt" ] && [ "$8" = "-of" ] || exit 11
            /usr/bin/afinfo "$4" | /usr/bin/grep -q '1 ch,  16000 Hz, Int16' || exit 12
            [ "${10:-}" = "-ng" ] || { printf 'stale text' > "$9.txt"; exit 13; }
            [ ! -e "$9.txt" ] || exit 14
            printf 'not transcript\n'
            printf '  Prueba en español.\n' > "$9.txt"
            """) { engine, recording in
            XCTAssertEqual(try engine.transcribe(recording: recording, language: "es"), "Prueba en español.")
        }
    }

    func testNonzeroExitAndMissingOutputAreNotTranscripts() throws {
        try withFixture(script: "#!/bin/sh\nexit 42\n") { engine, recording in
            XCTAssertThrowsError(try engine.transcribe(recording: recording, language: "es")) {
                guard case LocalDictationError.commandFailed(_, 42) = $0 else {
                    return XCTFail("Unexpected error: \($0)")
                }
            }
        }
        try withFixture(script: "#!/bin/sh\nprintf 'diagnostic only'\n") { engine, recording in
            XCTAssertThrowsError(try engine.transcribe(recording: recording, language: "es")) {
                guard case LocalDictationError.noTranscript = $0 else { return XCTFail("Unexpected error: \($0)") }
            }
        }
    }

    private func withFixture(script: String, run: (LocalWhisper, URL) throws -> Void) throws {
        try withDirectory { directory in
            let executable = directory.appendingPathComponent("stub-whisper")
            try script.write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let model = directory.appendingPathComponent("model with spaces.bin")
            try Data([1]).write(to: model)
            let recording = directory.appendingPathComponent("input.caf")
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
            buffer.frameLength = 4800
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for channel in 0..<2 {
                for frame in 0..<4800 { channels[channel][frame] = sin(Float(frame) * 0.05) * 0.1 }
            }
            let writer = try AudioCaptureWriter(url: recording, format: format)
            writer.append(buffer)
            XCTAssertEqual(try writer.close(), 4800)
            XCTAssertEqual(try AVAudioFile(forReading: recording).length, 4800)
            try run(LocalWhisper(executable: executable, model: model), recording)
        }
    }

    private func withDirectory(_ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Whisper tests " + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try run(directory)
    }
}
