//
//  KlickCLIharnessSession.swift
//  cursor-buddy
//
//  Minimal headless CLI harness runner for user-connected external harnesses.
//  Spawns the configured executable directly with Process.arguments (never a
//  shell string), merges stdout+stderr, streams complete lines as they arrive,
//  and supports cooperative + signal-based cancellation.
//

import Darwin
import Foundation

nonisolated enum KlickCLIHarnessError: LocalizedError, Sendable {
    case executableNotFound(harnessName: String, executableNames: [String])
    case launchFailed(harnessName: String, underlyingDescription: String)
    case nonZeroExit(harnessName: String, status: Int32, outputSnippet: String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound(let harnessName, let executableNames):
            let joined = executableNames.joined(separator: ", ")
            return "\(harnessName) executable could not be found (\(joined))."
        case .launchFailed(let harnessName, let underlyingDescription):
            return "Failed to launch \(harnessName): \(underlyingDescription)"
        case .nonZeroExit(let harnessName, let status, let outputSnippet):
            if outputSnippet.isEmpty {
                return "\(harnessName) exited with status \(status)."
            }
            return "\(harnessName) exited with status \(status): \(outputSnippet)"
        }
    }
}

final class KlickCLIHarnessSession {
    let harness: KlickCLIHarness

    private nonisolated enum StreamEvent: Sendable {
        case line(String)
        case finished(Result<String, Error>)
    }

    private nonisolated final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private let harnessName: String
        private var process: Process?
        private var outputHandle: FileHandle?
        private var isCancelled = false
        private var didReachEOF = false
        private var terminationStatus: Int32?
        private var didFinish = false
        private var lineBuffer = Data()
        private var fullOutputData = Data()
        private var continuation: AsyncStream<StreamEvent>.Continuation?

        init(harnessName: String) {
            self.harnessName = harnessName
        }

        func configure(
            process: Process,
            outputHandle: FileHandle,
            continuation: AsyncStream<StreamEvent>.Continuation
        ) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if isCancelled {
                return false
            }
            self.process = process
            self.outputHandle = outputHandle
            self.continuation = continuation
            return true
        }

        func resetOnLaunchFailure() {
            lock.lock()
            let handle = outputHandle
            let cont = continuation
            process = nil
            outputHandle = nil
            continuation = nil
            didFinish = true
            lock.unlock()

            handle?.readabilityHandler = nil
            cont?.finish()
        }

        func handleReadability(_ handle: FileHandle) {
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                lock.lock()
                flushRemainingLineLocked()
                didReachEOF = true
                tryFinishLocked()
                lock.unlock()
                return
            }

            lock.lock()
            fullOutputData.append(chunk)
            lineBuffer.append(chunk)
            while let newlineIndex = lineBuffer.firstIndex(of: 0x0A) {
                var lineData = lineBuffer[..<newlineIndex]
                lineBuffer.removeSubrange(...newlineIndex)
                if lineData.last == 0x0D {
                    lineData = lineData.dropLast()
                }
                let line = String(decoding: lineData, as: UTF8.self)
                continuation?.yield(.line(line))
            }
            lock.unlock()
        }

        func handleTermination(status: Int32) {
            lock.lock()
            terminationStatus = status
            let needsEOFFallback = !didReachEOF && !didFinish
            tryFinishLocked()
            lock.unlock()

            guard needsEOFFallback else { return }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                guard !self.didReachEOF && !self.didFinish else {
                    self.lock.unlock()
                    return
                }
                let handle = self.outputHandle
                self.flushRemainingLineLocked()
                self.didReachEOF = true
                self.tryFinishLocked()
                self.lock.unlock()
                handle?.readabilityHandler = nil
            }
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let proc = process
            lock.unlock()

            guard let proc, proc.isRunning else { return }
            let pid = proc.processIdentifier
            proc.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) { [weak proc] in
                guard let proc, proc.isRunning, pid > 0 else { return }
                Darwin.kill(pid, SIGKILL)
            }
        }

        private func flushRemainingLineLocked() {
            guard !lineBuffer.isEmpty else { return }
            var remaining = lineBuffer[...]
            if remaining.last == 0x0D {
                remaining = remaining.dropLast()
            }
            lineBuffer.removeAll(keepingCapacity: false)
            let line = String(decoding: remaining, as: UTF8.self)
            continuation?.yield(.line(line))
        }

        private func tryFinishLocked() {
            guard didReachEOF, let status = terminationStatus, !didFinish else {
                return
            }
            didFinish = true
            let handle = outputHandle
            outputHandle = nil
            process = nil
            let fullOutput = String(decoding: fullOutputData, as: UTF8.self)
            let cont = continuation
            continuation = nil
            let cancelled = isCancelled

            // Clear readabilityHandler outside lock safety via local capture.
            handle?.readabilityHandler = nil

            if cancelled {
                cont?.yield(.finished(.failure(CancellationError())))
            } else if status == 0 {
                cont?.yield(.finished(.success(fullOutput)))
            } else {
                let snippet = Self.tailSnippet(from: fullOutput)
                cont?.yield(.finished(.failure(KlickCLIHarnessError.nonZeroExit(
                    harnessName: harnessName,
                    status: status,
                    outputSnippet: snippet
                ))))
            }
            cont?.finish()
        }

        private static func tailSnippet(from output: String) -> String {
            let lines = output
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return "" }
            let joined = lines.suffix(3).joined(separator: " | ")
            if joined.count <= 300 {
                return joined
            }
            return String(joined.suffix(300))
        }
    }

    private let processBox: ProcessBox

    init(harness: KlickCLIHarness) {
        self.harness = harness
        self.processBox = ProcessBox(harnessName: harness.displayName)
    }

    nonisolated func cancel() {
        processBox.cancel()
    }

    func run(
        prompt: String,
        workingDirectory: URL? = nil,
        onOutput: @MainActor (String) -> Void
    ) async throws -> String {
        try Task.checkCancellation()

        guard let executableURL = KlickHarnessAccess.executableURL(for: harness) else {
            throw KlickCLIHarnessError.executableNotFound(
                harnessName: harness.displayName,
                executableNames: harness.executableNames
            )
        }

        let resolvedWorkingDirectory = Self.resolvedWorkingDirectory(workingDirectory)
        let process = Process()
        process.executableURL = executableURL
        process.arguments = harness.arguments(forPrompt: prompt)
        process.currentDirectoryURL = resolvedWorkingDirectory
        process.environment = Self.augmentedEnvironment()
        process.standardInput = FileHandle.nullDevice

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        let readHandle = outputPipe.fileHandleForReading
        let (stream, continuation) = AsyncStream<StreamEvent>.makeStream()

        guard processBox.configure(
            process: process,
            outputHandle: readHandle,
            continuation: continuation
        ) else {
            continuation.finish()
            throw CancellationError()
        }

        let box = processBox
        readHandle.readabilityHandler = { handle in
            box.handleReadability(handle)
        }
        process.terminationHandler = { terminatedProcess in
            box.handleTermination(status: terminatedProcess.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            box.resetOnLaunchFailure()
            throw KlickCLIHarnessError.launchFailed(
                harnessName: harness.displayName,
                underlyingDescription: error.localizedDescription
            )
        }

        try? outputPipe.fileHandleForWriting.close()

        return try await withTaskCancellationHandler {
            var finalResult: Result<String, Error>?
            for await event in stream {
                switch event {
                case .line(let line):
                    onOutput(line)
                case .finished(let result):
                    finalResult = result
                }
            }
            guard let finalResult else {
                throw CancellationError()
            }
            return try finalResult.get()
        } onCancel: { [box] in
            box.cancel()
        }
    }

    private nonisolated static func resolvedWorkingDirectory(
        _ workingDirectory: URL?,
        fileManager: FileManager = .default
    ) -> URL {
        if let workingDirectory {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: workingDirectory.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return workingDirectory
            }
        }
        return fileManager.homeDirectoryForCurrentUser
    }

    private nonisolated static func augmentedEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let homeLocalBin = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true)
            .path
        let requiredPaths = [
            homeLocalBin,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        var seen = Set<String>()
        var merged: [String] = []
        let existing = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        for path in existing + requiredPaths where !path.isEmpty && seen.insert(path).inserted {
            merged.append(path)
        }
        environment["PATH"] = merged.joined(separator: ":")
        return environment
    }
}
