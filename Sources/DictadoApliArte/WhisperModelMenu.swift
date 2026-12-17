import AppKit
import UniformTypeIdentifiers

final class WhisperModelMenu: NSObject {
    private let paths = WhisperPaths()
    private var downloadTask: Task<Void, Never>?
    private var downloading: WhisperModel?
    private var status: String?
    var onStatus: ((String) -> Void)?

    func makeItem() -> NSMenuItem {
        let root = NSMenuItem(title: "Modelo Whisper", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        let store = WhisperModelStore(directory: paths.modelsDirectory)
        let hardware = WhisperHardware.detect(modelsDirectory: paths.modelsDirectory)
        let active = try? paths.model()
        let installed = Set(WhisperModel.allCases.filter { store.isInstalled($0) })
        let recommended = hardware.recommendation(installed: installed)
        let ram = Double(hardware.ram) / Double(WhisperHardware.gib)
        let disk = hardware.freeDisk.map { String(format: "%.1f GiB libres", Double($0) / Double(WhisperHardware.gib)) }
            ?? "espacio libre desconocido"
        let processor = hardware.appleSilicon ? "Apple Silicon" : "Intel"
        let summary = String(format: "%.0f GiB de RAM · %d núcleos · %@ · %@", ram, hardware.cores, processor, disk)
        menu.addItem(label(summary))
        if let model = downloading {
            menu.addItem(label("Descargando y verificando \(model.rawValue)…"))
        } else if let status {
            menu.addItem(label(status))
        }
        if recommended == nil { menu.addItem(label("Sin recomendación para los recursos disponibles")) }
        if let active { menu.addItem(label("En uso: \(active.lastPathComponent)")) }
        if let override = paths.environment["DICTADO_WHISPER_MODEL"], !override.isEmpty {
            menu.addItem(label("DICTADO_WHISPER_MODEL tiene prioridad"))
        }
        menu.addItem(.separator())
        for model in WhisperModel.allCases {
            let suffix = model == recommended ? " · Recomendado" : ""
            let size = ByteCountFormatter.string(fromByteCount: Int64(model.artifact.size), countStyle: .file)
            let exists = installed.contains(model)
            let title = exists ? "Usar \(model.rawValue)\(suffix)" : "Descargar \(model.rawValue) (\(size))\(suffix)"
            let item = NSMenuItem(title: title, action: #selector(selectModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.rawValue
            item.state = active?.standardizedFileURL == store.location(of: model).standardizedFileURL ? .on : .off
            item.isEnabled = downloading == nil
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let choose = NSMenuItem(title: "Elegir archivo GGML…", action: #selector(chooseFile), keyEquivalent: "")
        choose.target = self
        choose.isEnabled = downloading == nil
        menu.addItem(choose)
        if downloading != nil {
            let cancel = NSMenuItem(title: "Cancelar descarga", action: #selector(cancelDownload), keyEquivalent: "")
            cancel.target = self
            menu.addItem(cancel)
        }
        root.submenu = menu
        return root
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard downloading == nil, let value = sender.representedObject as? String,
              let model = WhisperModel(rawValue: value) else { return }
        let store = WhisperModelStore(directory: paths.modelsDirectory)
        if store.isInstalled(model) {
            select(store.location(of: model))
            return
        }

        downloading = model
        onStatus?("Descargando y verificando \(model.rawValue)…")
        downloadTask = Task { @MainActor [weak self] in
            defer { self?.downloading = nil; self?.downloadTask = nil }
            do {
                let url = try await store.download(model)
                try Task.checkCancellation()
                self?.select(url)
            } catch {
                let message = Task.isCancelled ? "Descarga cancelada." : "No se pudo descargar el modelo: \(error.localizedDescription)"
                self?.status = message
                self?.onStatus?(message)
            }
        }
    }

    @objc private func cancelDownload() {
        downloadTask?.cancel()
    }

    @objc private func chooseFile() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        picker.begin { [weak self] result in
            guard result == .OK, let url = picker.url else { return }
            guard WhisperPaths.isModelFile(url) else {
                self?.onStatus?(LocalDictationError.modelMissing.localizedDescription)
                return
            }
            self?.select(url)
        }
    }

    private func select(_ url: URL) {
        paths.defaults.set(url.path, forKey: WhisperPaths.modelPreference)
        if let override = paths.environment["DICTADO_WHISPER_MODEL"], !override.isEmpty {
            status = "Selección guardada; prevalece DICTADO_WHISPER_MODEL."
        } else {
            status = "Modelo seleccionado: \(url.lastPathComponent)"
        }
        if let status { onStatus?(status) }
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
