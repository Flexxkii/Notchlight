import Foundation
import Testing
@testable import CodexIntegration

struct CodexExecutableTests {
    @Test func searchesNativeDesktopBinariesAndKnownStandaloneLocations() {
        let candidates = CodexExecutable.candidates(homeDirectory: URL(fileURLWithPath: "/Users/test"))
        #expect(candidates.first?.path == "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        #expect(candidates.contains(URL(fileURLWithPath: "/Users/test/Applications/Codex.app/Contents/Resources/codex")))
        #expect(candidates.contains(URL(fileURLWithPath: "/opt/homebrew/bin/codex")))
        #expect(!candidates.contains { $0.path.hasSuffix("codex-cli/bin/codex") })
    }

    @Test func rejectsOtherSigners() {
        let process = Process()
        let expected: CodexUsageError
        if #available(macOS 14.4, *) { expected = .executableUnavailable }
        else { expected = .secureLaunchUnavailable }
        #expect(throws: expected) {
            try CodexExecutable.configure(process, candidates: [URL(fileURLWithPath: "/usr/bin/true")])
        }
        #expect(process.executableURL == nil)
    }

    // Exercise the real signatures when an official desktop installation is available.
    private static let desktopCLI = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")

    @available(macOS 14.4, *)
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: desktopCLI.path)))
    func permitsOfficialCLIAndBindsIdentityAtLaunch() throws {
        let process = Process()
        let otherSigner = URL(fileURLWithPath: "/usr/bin/true")
        try CodexExecutable.configure(process, candidates: [otherSigner, Self.desktopCLI])
        #expect(process.executableURL == Self.desktopCLI)
        process.arguments = ["--version"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let mismatch = Process()
        try CodexExecutable.configure(mismatch, candidates: [Self.desktopCLI])
        mismatch.executableURL = otherSigner
        // Darwin can report denial synchronously or kill the child during exec.
        do { try mismatch.run() } catch { return }
        mismatch.waitUntilExit()
        #expect(mismatch.terminationReason == .uncaughtSignal && mismatch.terminationStatus == SIGKILL)
    }
}
