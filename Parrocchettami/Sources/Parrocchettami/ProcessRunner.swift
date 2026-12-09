import Foundation

protocol ProcessRunning {
    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws -> ProcessOutput
}

extension ProcessRunning {
    func run(
        executableURL: URL,
        arguments: [String]
    ) async throws -> ProcessOutput {
        try await run(
            executableURL: executableURL,
            arguments: arguments,
            environment: minimalSubprocessEnvironment()
        )
    }
}

func minimalSubprocessEnvironment() -> [String: String] {
    var env: [String: String] = [:]
    if let home = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
        env["PARROCCHETTAMI_HOME"] = home
    }
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    if let dyldFallback = ProcessInfo.processInfo.environment["DYLD_FALLBACK_LIBRARY_PATH"] {
        env["DYLD_FALLBACK_LIBRARY_PATH"] = dyldFallback
    }
    return env
}

struct ProcessOutput {
    let terminationStatus: Int32
    let stdoutData: Data
    let stderrData: Data

    init(terminationStatus: Int32, stdoutData: Data, stderrData: Data = Data()) {
        self.terminationStatus = terminationStatus
        self.stdoutData = stdoutData
        self.stderrData = stderrData
    }

    /// Compatibility initializer for tests and callers that only produce stdout.
    init(terminationStatus: Int32, data: Data) {
        self.init(terminationStatus: terminationStatus, stdoutData: data)
    }

    var stdoutText: String {
        String(data: stdoutData, encoding: .utf8) ?? "(binary stdout)"
    }

    var stderrText: String {
        String(data: stderrData, encoding: .utf8) ?? "(binary stderr)"
    }

    var text: String {
        [stdoutText, stderrText]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

enum ProcessRunnerError: LocalizedError {
    case cancelled
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return nil
        case .launchFailed(let message):
            return message
        }
    }
}

final class ProcessRunner: ProcessRunning {
    private let lock = NSLock()
    private let beforeLaunch: (() -> Void)?
    private var currentProcess: Process?
    private var cancellationRequested = false

    init(beforeLaunch: (() -> Void)? = nil) {
        self.beforeLaunch = beforeLaunch
    }

    /// Starts one logical job made up of one or more sequential subprocesses.
    /// Cancellation remains sticky for the whole job, including gaps before a
    /// process launches and the Metal-to-CPU retry boundary.
    func beginCancellationScope() {
        lock.lock()
        precondition(currentProcess == nil, "Cannot begin a process job while another process is active")
        cancellationRequested = false
        lock.unlock()
    }

    func endCancellationScope() {
        lock.lock()
        if currentProcess == nil {
            cancellationRequested = false
        }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancellationRequested = true
        let process = currentProcess
        lock.unlock()

        if process?.isRunning == true {
            process?.terminate()
        }
    }

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String] = minimalSubprocessEnvironment()
    ) async throws -> ProcessOutput {
        try await run(executableURL: executableURL, arguments: arguments,
                      environment: environment, onStandardError: nil)
    }

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String] = minimalSubprocessEnvironment(),
        onStandardError: (@Sendable (Data) -> Void)?
    ) async throws -> ProcessOutput {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                let stdoutBuffer = LockedDataBuffer()
                let stderrBuffer = LockedDataBuffer()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()

                process.executableURL = executableURL
                process.arguments = arguments
                process.environment = environment
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                lock.lock()
                let wasCancelledBeforeLaunch = cancellationRequested
                if !wasCancelledBeforeLaunch {
                    currentProcess = process
                }
                lock.unlock()

                guard !wasCancelledBeforeLaunch else {
                    continuation.resume(throwing: ProcessRunnerError.cancelled)
                    return
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    stdoutBuffer.append(handle.availableData)
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    stderrBuffer.append(data)
                    onStandardError?(data)
                }

                process.terminationHandler = { [weak self] proc in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    stdoutBuffer.append(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    let remainingError = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    stderrBuffer.append(remainingError)
                    onStandardError?(remainingError)

                    if self?.finishProcess(proc) == true {
                        continuation.resume(throwing: ProcessRunnerError.cancelled)
                    } else {
                        continuation.resume(returning: ProcessOutput(
                            terminationStatus: proc.terminationStatus,
                            stdoutData: stdoutBuffer.snapshot(),
                            stderrData: stderrBuffer.snapshot()
                        ))
                    }
                }

                beforeLaunch?()
                lock.lock()
                let wasCancelledAtLaunch = cancellationRequested
                if wasCancelledAtLaunch, currentProcess === process {
                    currentProcess = nil
                }
                lock.unlock()
                guard !wasCancelledAtLaunch else {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: ProcessRunnerError.cancelled)
                    return
                }

                do {
                    try process.run()
                    lock.lock()
                    let cancelledWhileLaunching = cancellationRequested
                    lock.unlock()
                    if cancelledWhileLaunching, process.isRunning {
                        process.terminate()
                    }
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    if finishProcess(process) {
                        continuation.resume(throwing: ProcessRunnerError.cancelled)
                    } else {
                        continuation.resume(throwing: ProcessRunnerError.launchFailed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            cancel()
        }
    }

    private func finishProcess(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasCancelled = cancellationRequested
        if currentProcess === process {
            currentProcess = nil
        }
        return wasCancelled
    }
}

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ newData: Data) {
        lock.lock()
        data.append(newData)
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
