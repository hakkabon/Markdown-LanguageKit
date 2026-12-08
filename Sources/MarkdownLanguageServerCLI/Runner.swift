import Foundation
import MarkdownLanguageTooling
import LanguageToolingLSP
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@main
struct Runner {
    static func main() async {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.elementsEqual(["--help"]) {
            print("markdown-language-server [--stdio]\nMarkdown definitions, references, safe label rename and recovery actions. See Docs/LanguageServer.md.")
            return
        }
        guard arguments.allSatisfy({ $0 == "--stdio" }) else {
            FileHandle.standardError.write(Data("Usage: markdown-language-server [--stdio]\n".utf8)); exit(2)
        }
        let server = ProviderLanguageServer(provider: MarkdownProvider(), name: "markdown-language-server",
            supportsDefinitions: true, recoveryReplacement: MarkdownProvider.recoveryReplacement, supportsReferences: true, supportsRename: true)
        exit(await LanguageServerStdio.run(process: { await server.process($0) },
                                          terminationStatus: { await server.terminationStatus }))
    }
}
