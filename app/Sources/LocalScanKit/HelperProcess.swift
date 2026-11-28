import Foundation

final class HelperJob: @unchecked Sendable {
    private let state = LockedValue<pid_t?>(nil)
    private let killGrace: TimeInterval

    init(killGrace: TimeInterval) {
        self.killGrace = killGrace
    }

    func attach(_ pid: pid_t) {
        state.withLock { $0 = pid }
    }

    func detach() {
        state.withLock { $0 = nil }
    }

    func signal(_ value: Int32) {
        state.withLock { pid in
            if let pid { kill(pid, value) }
        }
    }

    func terminate() {
        let target = state.withLock { $0 }
        guard let target else { return }
        signal(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { [self] in
            let still = state.withLock { $0 }
            if still == target { signal(SIGKILL) }
        }
    }
}

enum HelperOutcome: Equatable, Sendable {
    case launchFailed
    case exited(Int32)
    case signaled(Int32)
    case timedOut
    case aborted
}

struct HelperLaunch: Sendable {
    var executable: URL
    var arguments: [String]
    var environment: [String: String]
    var silenceTimeout: TimeInterval
}

enum HelperProcess {
    static func run(
        _ launch: HelperLaunch,
        job: HelperJob,
        onChunk: @escaping @Sendable (Data) -> Bool
    ) async -> HelperOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(launch, job: job, onChunk: onChunk))
            }
        }
    }

    private struct Flags {
        var lastOutput = Date()
        var timedOut = false
        var aborted = false
    }

    private static func runBlocking(
        _ launch: HelperLaunch,
        job: HelperJob,
        onChunk: @Sendable (Data) -> Bool
    ) -> HelperOutcome {
        let process = Process()
        process.executableURL = launch.executable
        process.arguments = launch.arguments
        process.environment = launch.environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .launchFailed
        }
        job.attach(process.processIdentifier)
        let flags = LockedValue(Flags())
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
        let poll = max(0.01, min(1.0, launch.silenceTimeout / 4))
        timer.schedule(deadline: .now() + poll, repeating: poll)
        let timeout = launch.silenceTimeout
        timer.setEventHandler {
            let expired = flags.withLock { value -> Bool in
                if !value.timedOut, Date().timeIntervalSince(value.lastOutput) > timeout {
                    value.timedOut = true
                    return true
                }
                return false
            }
            if expired { job.signal(SIGKILL) }
        }
        timer.resume()
        let reader = pipe.fileHandleForReading
        while true {
            guard let chunk = try? reader.read(upToCount: 65536), !chunk.isEmpty else { break }
            flags.withLock { $0.lastOutput = Date() }
            if !onChunk(chunk) {
                flags.withLock { $0.aborted = true }
                job.signal(SIGKILL)
                break
            }
        }
        process.waitUntilExit()
        job.detach()
        timer.cancel()
        try? reader.close()
        let final = flags.withLock { $0 }
        if final.timedOut { return .timedOut }
        if final.aborted { return .aborted }
        switch process.terminationReason {
        case .uncaughtSignal: return .signaled(process.terminationStatus)
        default: return .exited(process.terminationStatus)
        }
    }
}
