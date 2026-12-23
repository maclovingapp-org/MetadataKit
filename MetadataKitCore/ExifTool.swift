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
        case let .invalidArgument(arg): "A file name contains a line break, which ExifTool can't accept: \(arg)"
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
    private let dataArrived = DispatchSemaphore(value: 0)
    private var process: Process?
    private var input: FileHandle?
    private var outBuffer = Data()
    private var errBuffer = Data()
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

    /// The ExifTool version, e.g. "13.67".
    public func version() async throws -> String {
        try await execute(["-ver"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func shutDown() {
        lock.lock()
        let process = self.process
        let input = self.input
        self.process = nil
        self.input = nil
        lock.unlock()
        guard let process else { return }
        if process.isRunning {
            try? input?.write(contentsOf: Data("-stay_open\nFalse\n".utf8))
            try? input?.close()
            let deadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < deadline { usleep(20_000) }
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: - Private (runs on `queue`)

    private func startIfNeeded() throws {
        if let process, process.isRunning { return }
        guard FileManager.default.isExecutableFile(atPath: ExifToolSession.perlURL.path) else { throw ExifToolError.perlMissing }
        guard FileManager.default.fileExists(atPath: exiftoolURL.path) else { throw ExifToolError.notFound }

        let process = Process()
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
        lock.lock()
        outBuffer.removeAll()
        errBuffer.removeAll()
        lock.unlock()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.append(handle.availableData, toError: false, handle: handle)
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.append(handle.availableData, toError: true, handle: handle)
        }
        process.terminationHandler = { [weak self] _ in self?.dataArrived.signal() }
        do {
            try process.run()
        } catch {
            throw ExifToolError.launchFailed(error.localizedDescription)
        }
        self.process = process
        self.input = stdin.fileHandleForWriting
    }

    private func append(_ data: Data, toError: Bool, handle: FileHandle) {
        if data.isEmpty { handle.readabilityHandler = nil }
        lock.lock()
        if toError { errBuffer.append(data) } else { outBuffer.append(data) }
        lock.unlock()
        dataArrived.signal()
    }

    private func run(_ arguments: [String], timeout: TimeInterval) throws -> ExifToolOutput {
        for arg in arguments where arg.contains("\n") || arg.contains("\r") {
            throw ExifToolError.invalidArgument(arg)
        }
        try startIfNeeded()
        counter += 1
        let id = counter
        let marker = Data("{ready\(id)}\n".utf8)
        var payload = arguments
        payload += ["-echo4", "{ready\(id)}", "-execute\(id)"]
        let text = payload.joined(separator: "\n") + "\n"
        do {
            try input?.write(contentsOf: Data(text.utf8))
        } catch {
            process = nil
            throw ExifToolError.processEnded(error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            let outRange = outBuffer.range(of: marker)
            let errRange = errBuffer.range(of: marker)
            if let outRange, let errRange {
                let out = outBuffer.subdata(in: outBuffer.startIndex..<outRange.lowerBound)
                let err = errBuffer.subdata(in: errBuffer.startIndex..<errRange.lowerBound)
                outBuffer.removeSubrange(outBuffer.startIndex..<outRange.upperBound)
                errBuffer.removeSubrange(errBuffer.startIndex..<errRange.upperBound)
                lock.unlock()
                return ExifToolOutput(stdout: String(decoding: out, as: UTF8.self), stderr: String(decoding: err, as: UTF8.self))
            }
            let leftover = String(decoding: errBuffer, as: UTF8.self)
            lock.unlock()
            if let process, !process.isRunning {
                self.process = nil
                throw ExifToolError.processEnded(leftover.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if Date() > deadline {
                shutDown()
                throw ExifToolError.timedOut
            }
            _ = dataArrived.wait(timeout: .now() + 0.25)
        }
    }
}
