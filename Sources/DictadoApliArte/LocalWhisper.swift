import Foundation
import OSLog

enum LocalDictationError: LocalizedError {
    case microphonePermission, noInput, noAudio, binaryMissing, modelMissing, unsupportedLocale
    case commandFailed(String, Int32), noTranscript

    var statusTitle: String {
        switch self {
        case .microphonePermission: return "Falta permiso"
        case .binaryMissing: return "Falta el motor"
        case .modelMissing: return "Falta el modelo"
        default: return "Error al dictar"
        }
    }

    var errorDescription: String? {
        switch self {
        case .microphonePermission: return "Permite el acceso al micrófono en Ajustes del Sistema."
        case .noInput: return "No hay una entrada de micrófono disponible."
        case .noAudio: return "No se capturó audio. Mantén pulsado el atajo mientras hablas."
        case .binaryMissing: return "No se encontró whisper-cli. Instala whisper.cpp con Homebrew."
        case .modelMissing: return "No se encontró un modelo Whisper multilingüe. Elige un archivo GGML en Ajustes."
        case .unsupportedLocale: return "El idioma seleccionado no es compatible."
        case .commandFailed(let name, let status): return "\(name) falló (código \(status)). Comprueba el modelo y la instalación."
        case .noTranscript: return "No se detectó texto en la grabación."
        }
    }
}

struct WhisperPaths {
    static let modelPreference = "DictadoApliArte.WhisperModelPath"
    var environment = ProcessInfo.processInfo.environment
    var defaults = UserDefaults.standard
    var home = FileManager.default.homeDirectoryForCurrentUser

    var modelsDirectory: URL {
        home.appendingPathComponent("Library/Application Support/DictadoApliArte/Models", isDirectory: true)
    }

    func executable() throws -> URL {
        let path = environment["PATH", default: ""].split(separator: ":").map(String.init)
        let candidates = ["/opt/homebrew/bin", "/usr/local/bin"] + path.filter { $0.hasPrefix("/") }
        let override = environment["DICTADO_WHISPER_CLI"].flatMap { $0.isEmpty ? nil : $0 }
        let paths = override.map { [($0 as NSString).expandingTildeInPath] }
            ?? candidates.map { $0 + "/whisper-cli" }
        guard let found = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw LocalDictationError.binaryMissing
        }
        return URL(fileURLWithPath: found)
    }

    func model() throws -> URL {
        let configured = [environment["DICTADO_WHISPER_MODEL"], defaults.string(forKey: Self.modelPreference)]
            .compactMap { $0 }.first { !$0.isEmpty }
        let paths = configured.map { [URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)] }
            ?? ([WhisperModel.small, .base, .tiny, .medium, .turbo]).map {
                modelsDirectory.appendingPathComponent($0.filename)
            }
        guard let found = paths.first(where: Self.isModelFile) else {
            throw LocalDictationError.modelMissing
        }
        return found
    }

    static func isModelFile(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "bin",
              !url.deletingPathExtension().lastPathComponent.split(separator: "-").contains(where: { $0.hasSuffix(".en") }),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? 0) > 0 else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }
}

struct LocalWhisper {
    private static let logger = Logger(subsystem: "com.apliarte.dictado", category: "whisper")

    let executable: URL
    let model: URL

    static func language(for locale: String) throws -> String {
        switch locale.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
        case "es": return "es"
        case "en": return "en"
        default: throw LocalDictationError.unsupportedLocale
        }
    }

    func transcribe(recording: URL, language: String) throws -> String {
        let directory = recording.deletingLastPathComponent()
        let wav = directory.appendingPathComponent("speech.wav")
        let output = directory.appendingPathComponent("transcript")
        try Self.run(URL(fileURLWithPath: "/usr/bin/afconvert"), [
            "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", recording.path, wav.path
        ])
        let arguments = ["-m", model.path, "-f", wav.path, "-l", language, "-otxt", "-of", output.path]
        do {
            try Self.run(executable, arguments)
        } catch LocalDictationError.commandFailed(_, let status) {
            // Some macOS sessions cannot initialize Metal even when the host supports it.
            Self.logger.warning("whisper-cli exited with status \(status); retrying on CPU (-ng)")
            try? FileManager.default.removeItem(at: output.appendingPathExtension("txt"))
            try Self.run(executable, arguments + ["-ng"])
        }
        guard let text = try? String(contentsOf: output.appendingPathExtension("txt"), encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Self.logger.error("whisper-cli produced an empty transcript")
            throw LocalDictationError.noTranscript
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func run(_ executable: URL, _ arguments: [String]) throws {
        let process = Process()
        let stderrPipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        try process.run()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: stderrData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Self.logger.error("\(executable.lastPathComponent, privacy: .public) failed (exit \(process.terminationStatus)): \(detail.prefix(300), privacy: .public)")
            throw LocalDictationError.commandFailed(executable.lastPathComponent, process.terminationStatus)
        }
    }
}
