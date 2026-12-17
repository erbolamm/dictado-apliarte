import AppKit
import XCTest
@testable import DictadoApliArte

final class SoundFeedbackTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "DictadoApliArteTests.SoundFeedback.\(UUID().uuidString)"
        temporarySuites.append(suite)
        return (EphemeralUserDefaults(), suite)
    }

    func testEnabledByDefaultAndPersistsAcrossInstances() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let feedback = SoundFeedback(defaults: defaults, player: FakeSoundCuePlayer())
        XCTAssertTrue(feedback.isEnabled, "Dictation sounds must be enabled by default")

        feedback.isEnabled = false
        XCTAssertFalse(SoundFeedback(defaults: defaults, player: FakeSoundCuePlayer()).isEnabled)

        feedback.isEnabled = true
        XCTAssertTrue(SoundFeedback(defaults: defaults, player: FakeSoundCuePlayer()).isEnabled)
    }

    func testPlaysDistinctAudibleSystemSoundsForStartAndStop() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let player = FakeSoundCuePlayer()
        let feedback = SoundFeedback(defaults: defaults, player: player)

        feedback.playStart()
        feedback.playStop()

        XCTAssertEqual(player.played.count, 2)
        XCTAssertEqual(player.played[0].name, SoundFeedback.Cue.startListening.soundName)
        XCTAssertEqual(player.played[1].name, SoundFeedback.Cue.stopListening.soundName)
        XCTAssertNotEqual(player.played[0].name, player.played[1].name)
        XCTAssertEqual(player.played[0].volume, 0.90, accuracy: 0.001)
        XCTAssertEqual(player.played[1].volume, 0.90, accuracy: 0.001)
        XCTAssertNotNil(NSSound(named: NSSound.Name(SoundFeedback.Cue.startListening.soundName)))
        XCTAssertNotNil(NSSound(named: NSSound.Name(SoundFeedback.Cue.stopListening.soundName)))
    }

    func testDisabledPreferenceSuppressesAllCues() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let player = FakeSoundCuePlayer()
        let feedback = SoundFeedback(defaults: defaults, player: player)
        feedback.isEnabled = false

        feedback.playStart()
        feedback.playStop()

        XCTAssertTrue(player.played.isEmpty)
    }

    func testSystemSoundCuePlayerRetainsActiveSoundUntilDelegateFinishes() throws {
        let player = SystemSoundCuePlayer()
        XCTAssertEqual(player.activeSoundCount, 0)

        let sound = try XCTUnwrap(NSSound(named: NSSound.Name(SoundFeedback.Cue.startListening.soundName)))
        let copy = try XCTUnwrap(sound.copy() as? NSSound)
        player.play(named: SoundFeedback.Cue.startListening.soundName, volume: 0.0)
        // Playing a valid system sound must retain the active copy until didFinishPlaying fires.
        XCTAssertEqual(player.activeSoundCount, 1)

        // Calling delegate on an unrelated sound does not drop the retained active sound.
        player.sound(copy, didFinishPlaying: true)
        XCTAssertEqual(player.activeSoundCount, 1)
    }
}

private final class FakeSoundCuePlayer: SoundCuePlaying {
    struct Entry: Equatable {
        let name: String
        let volume: Float
    }

    private(set) var played: [Entry] = []

    func play(named name: String, volume: Float) {
        played.append(Entry(name: name, volume: volume))
    }
}
