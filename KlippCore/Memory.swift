import Darwin

/// The process's memory as Activity Monitor counts it (physical footprint), in MB, with the parts
/// that point at a cause: graphics (Metal textures, IOSurfaces, layer contents), neural (Vision
/// text recognition) and compressed (pages the system squeezed while idle).
public struct MemoryUsage: Equatable, Sendable {
    public let footprintMB: Int
    public let peakMB: Int
    public let graphicsMB: Int
    public let neuralMB: Int
    public let compressedMB: Int

    public static func current() -> MemoryUsage? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let mb = { (bytes: Int64) in Int(bytes / 1_048_576) }
        return MemoryUsage(footprintMB: mb(Int64(info.phys_footprint)),
                           peakMB: mb(info.ledger_phys_footprint_peak),
                           graphicsMB: mb(info.ledger_tag_graphics_footprint),
                           neuralMB: mb(info.ledger_tag_neural_footprint),
                           compressedMB: mb(Int64(info.compressed)))
    }

    public var summary: String {
        "mem=\(footprintMB) MB (peak \(peakMB), graphics \(graphicsMB), neural \(neuralMB), compressed \(compressedMB))"
    }

    /// For log lines: the current memory, or "mem=?" when the kernel does not answer.
    public static var summary: String { current()?.summary ?? "mem=?" }
}
