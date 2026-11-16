import Foundation
import Testing
@testable import MyNotch

struct PortClassificationTests {
    private func listener(_ number: Int, executable: String = "node", framework: String? = nil,
                          command: String? = nil) -> ListeningPort {
        var port = ListeningPort(port: number, pid: 1, processName: executable, uid: 0, addresses: ["127.0.0.1"])
        port.executable = executable
        port.command = command
        port.project = ProjectInfo(name: "app", root: "/workspace/app", framework: framework)
        return port
    }

    @Test func frontendAndBackendListenersStayVisible() {
        for port in [listener(4011, framework: "NestJS"), listener(4012, framework: "NestJS"),
                     listener(5174, framework: "Vite"), listener(5175, framework: "Vite")] {
            #expect(PortScanner.category(of: port) == .project)
        }
    }

    @Test func repoWorkingDirectoryAloneDoesNotMakeAnAppServer() {
        #expect(PortScanner.category(of: listener(9011)) == .other)
    }

    @Test func cliHelpersStayHiddenEvenFromAFrontendOrBackendFolder() {
        for executable in ["claude", "/opt/homebrew/bin/codex", "gemini"] {
            #expect(PortScanner.category(of: listener(57854, executable: executable, framework: "NestJS")) == .other)
        }
        let browserMCP = listener(9011, framework: "Vite",
                                  command: "node /Users/test/.npm/_npx/tool/node_modules/@browsermcp/mcp/dist/daemon.js")
        #expect(PortScanner.category(of: browserMCP) == .other)
    }

    @Test func homebrewServicesAreNotProjectServers() {
        var postgres = listener(5432, executable: "/opt/homebrew/bin/postgres")
        postgres.project = nil
        #expect(PortScanner.category(of: postgres) == .service)
    }
}
