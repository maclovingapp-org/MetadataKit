import Foundation

/// The commands that link the command-line tool into /usr/local/bin.
public enum ToolInstaller {
    static let link = "/usr/local/bin/metadatakit"

    /// For the Terminal.
    public static func terminalCommand(tool: String) -> String { "sudo ln -sf \(shellQuoted(tool)) \(link)" }

    /// AppleScript that asks for an administrator's password. The path is quoted twice, for the shell and for
    /// AppleScript: it depends on where someone put the app, and this runs as root.
    public static func appleScript(tool: String) -> String {
        let command = "mkdir -p /usr/local/bin && ln -sf \(shellQuoted(tool)) \(link)"
        let literal = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(literal)\" with administrator privileges"
    }

    static func shellQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
