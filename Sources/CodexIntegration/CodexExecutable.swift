import Foundation
import LightweightCodeRequirements
import Security

enum CodexExecutable {
    private static let teamID = "2DC432GLL2"
    private static let signingID = "codex"

    static func candidates(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let directories = [URL(fileURLWithPath: "/Applications"), homeDirectory.appendingPathComponent("Applications")]
        let bundled = directories.flatMap { directory in
            ["ChatGPT.app", "Codex.app"].flatMap { app in
                let resources = directory.appendingPathComponent("\(app)/Contents/Resources")
                // The current bin/codex is a shell wrapper. Launch the signed Mach-O itself.
                return ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex"].map {
                    resources.appendingPathComponent($0)
                }
            }
        }
        return bundled + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/usr/bin/codex"].map(URL.init(fileURLWithPath:))
    }

    static func configure(_ process: Process, candidates: [URL]) throws {
        guard #available(macOS 14.4, *) else { throw CodexUsageError.secureLaunchUnavailable }
        // The on-disk check selects the first matching installation. The kernel
        // checks the actual image at exec, even if the path changed after selection.
        var requirement: SecRequirement?
        let rule = """
        anchor apple generic
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        and certificate leaf[subject.OU] = "\(teamID)"
        and identifier "\(signingID)"
        """
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw CodexUsageError.launchFailed }
        let executable = candidates.first { url in
            guard FileManager.default.isExecutableFile(atPath: url.path) else { return false }
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
            return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
        }
        guard let executable else { throw CodexUsageError.executableUnavailable }
        process.launchRequirement = try .allOf {
            ValidationCategory(.developerID)
            TeamIdentifier(teamID)
            SigningIdentifier(signingID)
        }
        process.executableURL = executable
    }

    static func configure(_ process: Process) throws {
        try configure(process, candidates: candidates())
    }
}
