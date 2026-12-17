import Foundation
import Darwin

struct WhisperHardware {
    static let gib: UInt64 = 1 << 30
    static let diskReserve: UInt64 = 512 << 20

    let ram: UInt64
    let reclaimableRAM: UInt64?
    let cores: Int
    let appleSilicon: Bool
    let freeDisk: UInt64?

    static func detect(modelsDirectory: URL) -> Self {
        let process = ProcessInfo.processInfo
        #if arch(arm64)
        let nativeARM = true
        #else
        let nativeARM = false
        #endif
        let downloadDisk = freeSpace(at: modelsDirectory)
        let temporaryDisk = freeSpace(at: FileManager.default.temporaryDirectory)
        let disk = [downloadDisk, temporaryDisk].compactMap { $0 }
        return Self(ram: process.physicalMemory, reclaimableRAM: availableMemory(),
                    cores: sysctlInt("hw.physicalcpu") ?? process.activeProcessorCount,
                    appleSilicon: nativeARM || sysctlInt("hw.optional.arm64") == 1,
                    freeDisk: disk.count == 2 ? disk.min() : nil)
    }

    var safeRAM: UInt64 {
        let reserve: UInt64
        switch Double(ram) / Double(Self.gib) {
        case ...4.5: reserve = 5 * Self.gib / 2
        case ...8.5: reserve = 7 * Self.gib / 2
        case ...16.5: reserve = 5 * Self.gib
        case ...32.5: reserve = 7 * Self.gib
        default: reserve = 8 * Self.gib
        }
        let totalBudget = ram - min(ram, reserve)
        guard let reclaimableRAM else { return totalBudget }
        return min(totalBudget, reclaimableRAM - min(reclaimableRAM, 3 * Self.gib / 2))
    }

    func recommendation(installed: Set<WhisperModel> = []) -> WhisperModel? {
        WhisperModel.allCases.reversed().first { model in
            safeRAM >= model.estimatedRAM && ram >= model.minimumHostRAM && cores >= model.minimumCores &&
                (appleSilicon || !model.prefersAppleSilicon) &&
                (installed.contains(model) || (freeDisk ?? 0) >= model.requiredDisk)
        }
    }

    static func freeSpace(at url: URL) -> UInt64? {
        let fm = FileManager.default
        var existing = url
        while !fm.fileExists(atPath: existing.path), existing.path != "/" {
            existing.deleteLastPathComponent()
        }
        guard let attributes = try? fm.attributesOfFileSystem(forPath: existing.path),
              let free = attributes[.systemFreeSize] as? NSNumber else { return nil }
        return free.uint64Value
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout.size(ofValue: value)
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    private static func availableMemory() -> UInt64? {
        var statistics = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (UInt64(statistics.free_count) + UInt64(statistics.inactive_count)) * UInt64(vm_kernel_page_size)
    }
}
