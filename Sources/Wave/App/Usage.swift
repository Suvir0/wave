import Darwin
import Foundation

/// What Wave and Tidal are using, read from the system. Only sampled while someone is looking.
struct Usage: Sendable {
    struct Reading: Sendable, Equatable { var cpu = 0.0, memory = 0.0 }
    var wave = Reading(), tidal = Reading()
    private struct Raw { var time = 0.0, memory = 0.0 }

    /// Waits a moment between two looks, since processor use only means something over time.
    @concurrent static func measure(_ seconds: Double = 1.5) async -> Usage {
        let a = look(), start = Date.now; try? await Task.sleep(for: .seconds(seconds)); let b = look(), gone = max(0.1, Date.now.timeIntervalSince(start))
        func r(_ x: Raw, _ y: Raw) -> Reading { Reading(cpu: max(0, y.time - x.time) / gone, memory: y.memory) }
        return Usage(wave: r(a.0, b.0), tidal: r(a.1, b.1))
    }
    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    private static func look() -> (Raw, Raw) {
        var wave = Raw(), tidal = Raw(); let me = getpid()
        var pids = [pid_t](repeating: 0, count: 4096); let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var path = [CChar](repeating: 0, count: 4096)
        for p in pids.prefix(max(0, n)) where p > 0 {
            let mine = p == me
            if !mine { guard proc_pidpath(p, &path, UInt32(path.count)) > 0, path.withUnsafeBufferPointer({ strstr($0.baseAddress!, "/TIDAL.app/") }) != nil else { continue } }
            var i = rusage_info_v2()
            guard withUnsafeMutablePointer(to: &i, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V2, $0) } }) == 0 else { continue }
            let time = Double(i.ri_user_time + i.ri_system_time) * tick, memory = Double(i.ri_phys_footprint) / 1_048_576
            if mine { wave.time += time; wave.memory += memory } else { tidal.time += time; tidal.memory += memory }
        }
        return (wave, tidal)
    }
}
