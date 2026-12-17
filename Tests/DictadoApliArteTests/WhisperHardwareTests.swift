import XCTest
@testable import DictadoApliArte

final class WhisperHardwareTests: XCTestCase {
    private let gib = WhisperHardware.gib

    func testRAMTiersOnAppleSilicon() {
        for (ram, expected) in [(4, WhisperModel.tiny), (6, .base), (8, .small), (16, .medium), (24, .turbo)] {
            let hardware = WhisperHardware(ram: UInt64(ram) * gib, reclaimableRAM: nil,
                                           cores: 8, appleSilicon: true, freeDisk: 10 * gib)
            XCTAssertEqual(hardware.recommendation(), expected, "Host RAM: \(ram) GiB")
        }
    }

    func testIntelAndPhysicalCoreLimits() {
        let intel = WhisperHardware(ram: 32 * gib, reclaimableRAM: nil,
                                    cores: 12, appleSilicon: false, freeDisk: 10 * gib)
        let twoCores = WhisperHardware(ram: 32 * gib, reclaimableRAM: nil,
                                       cores: 2, appleSilicon: true, freeDisk: 10 * gib)
        XCTAssertEqual(intel.recommendation(), .medium)
        XCTAssertEqual(twoCores.recommendation(), .base)
    }

    func testCurrentMemoryOverridesTotalRAMBudget() {
        let hardware = WhisperHardware(ram: 32 * gib, reclaimableRAM: 2 * gib,
                                       cores: 12, appleSilicon: true, freeDisk: 10 * gib)
        XCTAssertEqual(hardware.safeRAM, gib / 2)
        XCTAssertEqual(hardware.recommendation(), .tiny)
        let exhausted = WhisperHardware(ram: 32 * gib, reclaimableRAM: 0,
                                        cores: 12, appleSilicon: true, freeDisk: 10 * gib)
        XCTAssertNil(exhausted.recommendation(installed: [.tiny]))
    }

    func testDiskDegradesRecommendationAndInstalledModelDoesNotNeedDownloadSpace() {
        let hardware = WhisperHardware(ram: 32 * gib, reclaimableRAM: nil, cores: 12,
                                       appleSilicon: true, freeDisk: WhisperModel.small.requiredDisk - 1)
        XCTAssertEqual(hardware.recommendation(), .base)
        XCTAssertEqual(hardware.recommendation(installed: [.medium]), .medium)
        let unknown = WhisperHardware(ram: 32 * gib, reclaimableRAM: nil,
                                      cores: 12, appleSilicon: true, freeDisk: nil)
        XCTAssertNil(unknown.recommendation())
    }

    func testVerifiesExactSizeAndHash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        let sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertNoThrow(try WhisperModelStore.verify(url, size: 3, sha256: sha))
        XCTAssertThrowsError(try WhisperModelStore.verify(url, size: 4, sha256: sha))
        try Data("xyz".utf8).write(to: url)
        XCTAssertThrowsError(try WhisperModelStore.verify(url, size: 3, sha256: sha))
    }
}
