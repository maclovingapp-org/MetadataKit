import Foundation

public enum ExifToolError: LocalizedError, Sendable {
    case notFound
    case perlMissing
    case launchFailed(String)
    case processEnded(String)
    case timedOut
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .notFound: "ExifTool is missing from Metadata Kit. Reinstall the app."
        case .perlMissing: "macOS's Perl (/usr/bin/perl) wasn't found. Metadata Kit needs it to run ExifTool."
        case let .launchFailed(reason): "ExifTool couldn't start: \(reason)"
        case let .processEnded(reason): "ExifTool stopped unexpectedly. \(reason)"
        case .timedOut: "ExifTool didn't answer in time."
        case let .invalidArgument(arg): "ExifTool can't accept this file name: \(arg)"
        }
    }
}

/// What one ExifTool command printed.
public struct ExifToolOutput: Sendable {
    public var stdout: String
    public var stderr: String

    /// Lines ExifTool prints as "Error: …" (failed) and "Warning: …" (worked, with a remark).
    public var errors: [String] { stderr.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Error") } }
    public var warnings: [String] { stderr.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Warning") } }
}

/// Finds the bundled ExifTool.
public enum ExifToolLocator {
    public static let environmentKey = "METADATAKIT_EXIFTOOL"

    public static func locate() -> URL? {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment[environmentKey], fm.fileExists(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("ExifTool/exiftool"))
        }
        // The command-line tool lives in Metadata Kit.app/Contents/Helpers and may be reached through a symlink.
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contents = exe.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contents.appendingPathComponent("Resources/ExifTool/exiftool"))
        }
        // The framework, inside Metadata Kit.app/Contents/Frameworks.
        let framework = Bundle(for: ExifToolSession.self).bundleURL
        candidates.append(framework.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/ExifTool/exiftool"))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }
}

/// One long-running ExifTool process in `-stay_open` mode. Commands run one at a time, in order.
/// Safe to share between tasks: every command is serialized on the session's own queue.
public final class ExifToolSession: @unchecked Sendable {
    public let exiftoolURL: URL
    public static let perlURL = URL(fileURLWithPath: "/usr/bin/perl")

    private let queue = DispatchQueue(label: "com.macloving.metadatakit.exiftool")
    private let lock = NSLock()
    /// Guarded by `lock`: `shutDown` can come from any thread.
    private var running: RunningTool?
    /// Used on `queue` only.
    private var counter = 0

    public init(exiftoolURL: URL) {
        self.exiftoolURL = exiftoolURL
    }

    /// A session with the bundled ExifTool.
    public static func bundled() throws -> ExifToolSession {
        guard let url = ExifToolLocator.locate() else { throw ExifToolError.notFound }
        return ExifToolSession(exiftoolURL: url)
    }

    deinit { shutDown() }

    /// Runs one ExifTool command (arguments as you'd type them, minus "exiftool").
    public func execute(_ arguments: [String], timeout: TimeInterval = 600) async throws -> ExifToolOutput {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try self.run(arguments, timeout: timeout)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// The blocking form, for the command-line tool.
    public func executeSync(_ arguments: [String], timeout: TimeInterval = 600) throws -> ExifToolOutput {
        try queue.sync { try run(arguments, timeout: timeout) }
    }

    /// The ExifTool version, e.g. "13.71".
    public func version() async throws -> String {
        try await execute(["-ver"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ends ExifTool, after the command it's working on if that takes less than two seconds.
    public func shutDown() {
        lock.lock()
        let tool = running
        running = nil
        lock.unlock()
        tool?.stop(politely: true)
    }

    // MARK: - Private (runs on `queue`)

    private func startIfNeeded() throws -> RunningTool {
        lock.lock()
        let current = running
        lock.unlock()
        if let current, current.isRunning { return current }
        guard FileManager.default.isExecutableFile(atPath: ExifToolSession.perlURL.path) else { throw ExifToolError.perlMissing }
        guard FileManager.default.fileExists(atPath: exiftoolURL.path) else { throw ExifToolError.notFound }
        let tool = try RunningTool(exiftoolURL: exiftoolURL)
        lock.lock()
        running = tool
        lock.unlock()
        return tool
    }

    /// One line of ExifTool's argument list. Line breaks, and what it would drop or read as a comment at the
    /// start of a line, need its C string form.
    static func argumentLine(_ argument: String) throws -> String {
        if argument.utf8.contains(0) { throw ExifToolError.invalidArgument(argument) }
        let needsEscape = argument.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
            || argument.hasPrefix("#") || argument.unicodeScalars.first?.properties.isWhitespace == true
        guard needsEscape else { return argument }
        var line = "#[CSTR]"
        for scalar in argument.unicodeScalars {
            switch scalar {
            case "\\": line += "\\\\"
            case "\n": line += "\\n"
            case "\r": line += "\\r"
            default: line.unicodeScalars.append(scalar)
            }
        }
        return line
    }

    private func run(_ arguments: [String], timeout: TimeInterval) throws -> ExifToolOutput {
        let lines = try arguments.map(ExifToolSession.argumentLine)
        let tool = try startIfNeeded()
        counter += 1
        let command = lines + ["-echo4", "{ready\(counter)}", "-execute\(counter)"]
        do {
            return try tool.send(command.joined(separator: "\n") + "\n", marker: Data("{ready\(counter)}\n".utf8), timeout: timeout)
        } catch {
            // Whatever it was doing has ended for good, so the caller can put the file back safely.
            tool.stop(politely: false)
            lock.lock()
            if running === tool { running = nil }
            lock.unlock()
            throw error
        }
    }
}

/// An ExifTool process with its pipes and what it has printed so far.
private final class RunningTool: @unchecked Sendable {
    private let process = Process()
    private let input: FileHandle
    private let dataArrived = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var out = Output(), err = Output()

    private struct Output {
        var data = Data()
        /// How much of `data` has already been searched for the marker.
        var searched = 0

        mutating func find(_ marker: Data) -> Range<Data.Index>? {
            let from = data.startIndex + max(0, searched - marker.count)
            let found = data.range(of: marker, in: from..<data.endIndex)
            searched = data.count
            return found
        }

        mutating func take(to range: Range<Data.Index>) -> String {
            let text = String(decoding: data[..<range.lowerBound], as: UTF8.self)
            data = Data(data[range.upperBound...])
            searched = 0
            return text
        }
    }

    init(exiftoolURL: URL) throws {
        process.executableURL = ExifToolSession.perlURL
        process.arguments = [exiftoolURL.path, "-stay_open", "True", "-@", "-", "-common_args", "-charset", "filename=utf8"]
        var environment = ProcessInfo.processInfo.environment
        environment["LANG"] = "en_US.UTF-8"
        environment["LC_ALL"] = "en_US.UTF-8"
        environment.removeValue(forKey: "PERL5LIB")
        environment.removeValue(forKey: "PERL5OPT")
        process.environment = environment

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        input = stdin.fileHandleForWriting
        // Writing to a process that just ended is an error to report, not a reason to end this one too.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        let arrived = dataArrived
        process.terminationHandler = { _ in arrived.signal() }
        do {
            try process.run()
        } catch {
            throw ExifToolError.launchFailed(error.localizedDescription)
        }
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.append(data, to: \.out)
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.append(data, to: \.err)
        }
    }

    var isRunning: Bool { process.isRunning }

    private func append(_ data: Data, to output: ReferenceWritableKeyPath<RunningTool, Output>) {
        lock.lock()
        self[keyPath: output].data.append(data)
        lock.unlock()
        dataArrived.signal()
    }

    func send(_ command: String, marker: Data, timeout: TimeInterval) throws -> ExifToolOutput {
        do {
            try input.write(contentsOf: Data(command.utf8))
        } catch {
            throw ExifToolError.processEnded(error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeout)
        var outRange: Range<Data.Index>?, errRange: Range<Data.Index>?
        while true {
            let isRunning = process.isRunning
            lock.lock()
            if outRange == nil { outRange = out.find(marker) }
            if errRange == nil { errRange = err.find(marker) }
            if let outRange, let errRange {
                let result = ExifToolOutput(stdout: out.take(to: outRange), stderr: err.take(to: errRange))
                lock.unlock()
                return result
            }
            let leftover = isRunning ? "" : String(decoding: err.data, as: UTF8.self)
            lock.unlock()
            if !isRunning {
                throw ExifToolError.processEnded(leftover.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if Date() > deadline { throw ExifToolError.timedOut }
            _ = dataArrived.wait(timeout: .now() + 0.25)
        }
    }

    /// Returns only when the process has ended.
    func stop(politely: Bool) {
        guard process.isRunning else { return }
        if politely {
            try? input.write(contentsOf: Data("-stay_open\nFalse\n".utf8))
            try? input.close()
            wait(seconds: 2)
        }
        if process.isRunning { process.terminate(); wait(seconds: 2) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL); wait(seconds: 2) }
    }

    private func wait(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning && Date() < deadline { usleep(10_000) }
    }
}
