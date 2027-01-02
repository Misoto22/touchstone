import Foundation
import Testing

@testable import Touchstone

struct PartTests {
    private let client = Client.made

    @Test func aProjectIsToldByItsParts() async throws {
        let project = try #require(try await client.projects().first)
        #expect(project.parts.map(\.part.kind) == [.web, .server, .infra, .ios])
        #expect(project.techs == ["React 19", "FastAPI", "Swift"])
        #expect(project.parts[0].url?.absoluteString == "https://github.com/example/lantern/tree/HEAD/frontend")
    }

    @Test func aVersionMakesNoOtherMark() {
        #expect(Tech("Next.js 16")?.mark == .picture("nextdotjs") && Tech("pip") == Tech("Python") && Tech("Cobol") == nil)
    }
}
