import Foundation
import CryptoKit
import Darwin

enum WhisperModel: String, CaseIterable {
    case tiny, base, small, medium
    case turbo = "large-v3-turbo"

    var filename: String { "ggml-\(rawValue).bin" }
    var downloadURL: URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/")!
            .appendingPathComponent(filename)
    }

    // Exact sizes and SHA-256 values are the upstream Git LFS metadata.
    var artifact: (size: UInt64, sha256: String) {
        switch self {
        case .tiny: return (77_691_713, "be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21")
        case .base: return (147_951_465, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe")
        case .small: return (487_601_967, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b")
        case .medium: return (1_533_763_059, "6c14d5adee5f86394037b4e4e8b59f1673b6cee10e3cf0b11bbdbee79c156208")
        case .turbo: return (1_624_555_275, "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69")
        }
    }

    var requiredDisk: UInt64 { artifact.size * 2 + WhisperHardware.diskReserve }
    var minimumHostRAM: UInt64 {
        let gib = WhisperHardware.gib
        switch self {
        case .tiny: return 4 * gib
        case .base: return 6 * gib
        case .small: return 8 * gib
        case .medium: return 16 * gib
        case .turbo: return 24 * gib
        }
    }
    var estimatedRAM: UInt64 {
        let mib: UInt64 = 1 << 20
        switch self {
        case .tiny: return 512 * mib
        case .base: return 768 * mib
        case .small: return 1_536 * mib
        case .medium: return 4_096 * mib
        case .turbo: return 4_096 * mib
        }
    }

    var minimumCores: Int {
        switch self {
        case .tiny, .base: return 2
        case .small: return 4
        case .medium: return 6
        case .turbo: return 8
        }
    }
    var prefersAppleSilicon: Bool { self == .turbo }
}

struct WhisperModelStore {
    let directory: URL
    var session = URLSession.shared

    func location(of model: WhisperModel) -> URL {
        directory.appendingPathComponent(model.filename)
    }

    func isInstalled(_ model: WhisperModel) -> Bool {
        let url = location(of: model)
        return WhisperPaths.isModelFile(url) &&
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(model.artifact.size)
    }

    func download(_ model: WhisperModel) async throws -> URL {
        let fm = FileManager.default
        guard [directory, fm.temporaryDirectory].allSatisfy({
            (WhisperHardware.freeSpace(at: $0) ?? 0) >= model.requiredDisk
        }) else { throw ModelDownloadError.insufficientDisk }

        let (temporary, response) = try await session.download(from: model.downloadURL)
        defer { try? fm.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https" else { throw ModelDownloadError.invalidResponse }

        try Self.verify(temporary, size: model.artifact.size, sha256: model.artifact.sha256)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: staged) }
        try fm.moveItem(at: temporary, to: staged)
        try Task.checkCancellation()
        let final = location(of: model)
        // Publish only verified files, in one rename on the destination volume.
        guard rename(staged.path, final.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return final
    }

    static func verify(_ url: URL, size: UInt64, sha256: String) throws {
        guard let expectedSize = Int(exactly: size),
              (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize == expectedSize else {
            throw ModelDownloadError.invalidFile
        }
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        var hash = SHA256()
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == sha256 else { throw ModelDownloadError.invalidFile }
    }
}

enum ModelDownloadError: LocalizedError {
    case insufficientDisk, invalidResponse, invalidFile

    var errorDescription: String? {
        switch self {
        case .insufficientDisk: return "No hay espacio libre suficiente para descargar y verificar este modelo."
        case .invalidResponse: return "El servidor no entregó el archivo del modelo."
        case .invalidFile: return "El tamaño o la suma de comprobación del modelo no coincide."
        }
    }
}
