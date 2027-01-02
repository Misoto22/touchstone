import Foundation
import Testing

@testable import Touchstone

@MainActor
struct RemoteTests {
    /// What a Mac sends before its film: how H.264 is to be read, 1600 points wide.
    private static let before = "700200152764002aac131460190083fa9a81010103c20109a0000428ee3cb0"

    private func data(_ hex: String) -> Data {
        var rest = hex[...], found = Data()
        while let byte = UInt8(rest.prefix(2), radix: 16) { found.append(byte); rest = rest.dropFirst(2) }
        return found
    }

    @Test func aFilmSaysHowLargeItIs() {
        let film = MacFilm()
        film.take(data(Self.before))
        #expect(film.size?.width == 1600)
        #expect(!film.isLive)
    }

    @Test func whatIsBrokenIsLeftOut() {
        let film = MacFilm()
        for length in 0..<12 { film.take(data(Self.before).prefix(length)) }
        film.take(Data("k".utf8))
        film.take(Data("x12345678".utf8))
        #expect(film.size == nil && !film.isLive)
    }

    @Test func aLineGoesWhereTheServiceIs() throws {
        let client = Client(server: try #require(URL(string: "https://studio.tail.ts.net")))
        #expect(client.url(of: .screen(machine: "studio")).absoluteString == "wss://studio.tail.ts.net/v1/control/machines/studio/screen")
    }

    @Test func anArrowIsTheOneThatTheProgramWants() {
        let line = TerminalLine()
        #expect(line.arrowBytes("A") == "\u{1b}[A")
        line.take(.data(Data("\u{1b}[?1h".utf8)))
        #expect(line.arrowBytes("A") == "\u{1b}OA" && line.state == .open)
        line.take(.data(Data("\u{1b}[?1h and \u{1b}[?1l".utf8)))
        #expect(line.arrowBytes("A") == "\u{1b}[A")
        line.take(.string(#"{"ended": 0}"#))
        #expect(line.state == .ended)
    }

    @Test func onlyTheCodeOfAComputerIsTaken() {
        #expect(ComputerLink.address(in: "touchstone://connect?to=https%3A%2F%2Fstudio.tail.ts.net") == "https://studio.tail.ts.net")
        #expect(ComputerLink.address(in: "https://example.com") == nil && ComputerLink.address(in: "touchstone://project?name=x") == nil && ComputerLink.address(in: "") == nil)
    }

    @Test func everyFaultOfAScreenHasItsCode() {
        #expect(ScreenFault(URLError(.notConnectedToInternet), status: nil) == .offline)
        #expect(ScreenFault(URLError(.badServerResponse), status: 401) == .refused)
        #expect(ScreenFault(URLError(.timedOut), status: nil) == .away)
        let all: [ScreenFault] = [.offline, .away, .refused, .mac(201, ""), .mac(202, ""), .mac(203, ""), .mac(204, ""), .unseen, .untouched, .locked, .stopped]
        #expect(Set(all.map(\.code)).count == all.count)
    }

    @Test func theLineIsWeakerTheLongerItTakes() {
        let strengths = [20, 100, 250, 900].map { MacFilm.Line(delay: $0, pictures: 60, megabits: 2).strength }
        #expect(strengths == strengths.sorted(by: >) && Set(strengths).count == 4)
    }
}
