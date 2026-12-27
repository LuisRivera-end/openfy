import Darwin
import Foundation

struct MemorySample: Codable, Equatable, Sendable {
    let at: Int64
    let appBytes: UInt64
    let webKitBytes: UInt64
    let webKitProcesses: Int
    var totalBytes: UInt64 { appBytes + webKitBytes }
}

/// Physical footprint of the app and of the WebKit processes that work for it. `leaks` sees neither.
enum MemorySampler {
    static func sample() -> MemorySample {
        let children = webKitProcesses()
        return MemorySample(at: MainThreadWatchdog.epochMs, appBytes: ownFootprint(),
                            webKitBytes: children.reduce(0) { $0 + footprint(of: $1) },
                            webKitProcesses: children.count)
    }

    static func ownFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func footprint(of pid: pid_t) -> UInt64 {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? usage.ri_phys_footprint : 0
    }

    private typealias ResponsiblePid = @convention(c) (pid_t) -> pid_t

    // Not public API. It only runs in measurements, and without it no WebKit process is counted.
    private static let responsiblePid: ResponsiblePid? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePid.self)
    }()

    private static func webKitProcesses() -> [pid_t] {
        guard let responsiblePid else { return [] }
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let found = pids.withUnsafeMutableBytes {
            proc_listallpids($0.baseAddress, Int32($0.count))
        }
        guard found > 0 else { return [] }
        let own = getpid()
        // Launched from a shell, macOS holds that shell responsible for the app and for its WebKit processes.
        let owners = [own, responsiblePid(own)]
        var path = [CChar](repeating: 0, count: 4_096)
        return pids.prefix(Int(found)).filter { pid in
            guard pid > 0, pid != own,
                  path.withUnsafeMutableBytes({ proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }) > 0
            else { return false }
            let name = String(cString: path)
            return (name.contains("com.apple.WebKit.WebContent") || name.contains("com.apple.WebKit.GPU"))
                && owners.contains(responsiblePid(pid))
        }
    }
}
