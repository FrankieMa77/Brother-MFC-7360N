import Foundation
import Testing

@testable import IPPKit

@Suite struct ProcessLauncherTests {
    @Test func capturesOutputExitCodeAndEnvironment() async throws {
        let launcher = SystemProcessLauncher()
        let result = try await launcher.run(
            executable: "/bin/sh", arguments: ["-c", "echo out; echo err >&2; echo $MFC_PROBE; exit 3"],
            environment: ["MFC_PROBE": "value"])
        #expect(result.exitCode == 3)
        #expect(result.standardOutput == "out\nvalue\n")
        #expect(result.standardError == "err\n")
    }

    @Test func missingExecutableThrows() async {
        await #expect(throws: (any Error).self) {
            _ = try await SystemProcessLauncher().run(executable: "/nonexistent/tool", arguments: [], environment: [:])
        }
    }

    @Test func resultInitializerDefaults() {
        #expect(ProcessResult(exitCode: 0) == ProcessResult(exitCode: 0, standardOutput: "", standardError: ""))
    }
}
