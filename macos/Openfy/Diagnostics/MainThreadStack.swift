import Darwin

/// Return addresses of the main thread, read from another thread. Only measurement runs use it.
enum MainThreadStack {
    static let depth = 400

    /// Innermost first. Empty on Intel, where the frame layout differs and nothing is measured.
    static func capture(_ thread: thread_t) -> [UInt64] {
        #if arch(arm64)
        // Nothing may allocate while the thread is suspended: it could hold the allocator lock.
        return [UInt64](unsafeUninitializedCapacity: depth) { buffer, count in
            guard thread_suspend(thread) == KERN_SUCCESS else { return }
            defer { thread_resume(thread) }
            var state = arm_thread_state64_t()
            var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
            let read = withUnsafeMutablePointer(to: &state) { pointer in
                pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                    thread_get_state(thread, ARM_THREAD_STATE64, $0, &size)
                }
            }
            guard read == KERN_SUCCESS else { return }
            buffer[0] = state.__pc
            count = 1
            var frame = state.__fp
            var link: (next: UInt64, address: UInt64) = (0, 0)
            while count < buffer.count, frame != 0 {
                var copied: vm_size_t = 0
                let result = withUnsafeMutablePointer(to: &link) {
                    vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &copied)
                }
                guard result == KERN_SUCCESS, link.address != 0 else { return }
                // System libraries sign their return addresses in the high bits.
                buffer[count] = link.address & 0x0000_7fff_ffff_ffff
                count += 1
                guard link.next > frame else { return }
                frame = link.next
            }
        }
        #else
        return []
        #endif
    }
}
