import Foundation

/// Renames a group of files together, so they can trade names or each take the next one's.
enum FileMover {
    struct Move {
        var from: URL
        var to: URL
        /// When something else has the name already, become "name (2)" instead of failing.
        var numbered = false
    }

    /// Where each file ended up, or why it kept its name. Never overwrites a file.
    static func perform(_ moves: [Move]) -> [Result<URL, any Error>] {
        let fm = FileManager.default
        func key(_ url: URL) -> String { url.path.precomposedStringWithCanonicalMapping.lowercased() }
        let sources = Set(moves.map { key($0.from) })
        // Only files going to a name another one still has (or their own in other letters) step aside first.
        var current = moves.map(\.from)
        var results = [Result<URL, any Error>?](repeating: nil, count: moves.count)
        for (index, move) in moves.enumerated() where sources.contains(key(move.to)) {
            let aside = temporaryName(nextTo: move.from)
            do {
                try fm.moveItem(at: move.from, to: aside)
                current[index] = aside
            } catch { results[index] = .failure(error) }
        }
        for (index, move) in moves.enumerated() where results[index] == nil {
            do {
                let target = move.numbered ? freeName(move.to) : move.to
                try fm.moveItem(at: current[index], to: target)
                results[index] = .success(target)
            } catch {
                results[index] = .failure(error)
                guard current[index] != move.from else { continue }
                let home = freeName(move.from)
                if (try? fm.moveItem(at: current[index], to: home)) != nil, home != move.from { results[index] = .success(home) }
            }
        }
        return results.map { $0! }
    }

    /// Hidden and short, so it's allowed whatever the length of the real name.
    static func temporaryName(nextTo url: URL) -> URL {
        let name = ".metadatakit-\(UUID().uuidString)"
        return url.deletingLastPathComponent().appendingPathComponent(url.pathExtension.isEmpty ? name : "\(name).\(url.pathExtension)")
    }

    private static func freeName(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        return folder.appendingPathComponent(RenamePattern.uniqueName(
            base: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension, taken: ChangePlanner.namesInFolder(folder)))
    }
}
