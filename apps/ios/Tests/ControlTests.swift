import Foundation
import Testing

@testable import Touchstone

private let client = Client.made

struct ControlTests {
    @Test func tellsMachinesSimulatorsAndWhatGoesOn() async throws {
        let control = try await client.control()
        #expect(control.machines.map(\.id) == ["studio", "mini", "workshop"] && control.machines[2].graphics?.memoryTotal == 12 * 1_073_741_824)
        #expect(control.going.map(\.place) == ["iPhone 18 Pro", "Workshop"] && control.going.map(\.activity) == [.building, .upgrading])
        #expect(control.machines[0].updates.first?.isOurs == false)
        #expect(try await client.systems().first?.models.map(\.kind) == [.iphone, .iphone, .ipad])
        #expect(try await client.apps(on: "SIM-PHONE").map(\.name) == ["Lantern", "Harbour"])
        #expect(try await client.picture(.picture(simulator: "SIM-PHONE", width: 300))?.isEmpty == false)
    }

    @Test func aMachineSaysNothingOfWhatItDoesNotMeasure() async throws {
        let mini = try await client.vitals(of: "mini")
        let now = try #require(mini.now)
        #expect(now.celsius == nil && now.graphics == nil && now.battery == nil && now.watts == nil)
        #expect(mini.past.count > 60 && mini.past.allSatisfy { $0.graphics == nil && $0.processor != nil })
        #expect(try await client.vitals(of: "workshop").now?.graphicsCelsius == 66)
        #expect(now.memoryShare.map { $0 > 0 && $0 < 1 } == true)
    }

    @Test func checkoutsOfOneAppStandTogether() async throws {
        let apps = try await client.control().apps
        #expect(apps.grouped("").map(\.name) == ["Harbour TV", "Lantern", "Toolkit Gallery"])
        #expect(apps.grouped("lantern dark").flatMap(\.apps).map(\.id) == ["b2"])
    }
}

struct ProviderTests {
    @Test func tellsWhatIsLeftAndWhoWorks() async throws {
        let providers = try await client.providers()
        #expect(providers.map(\.id) == ["claude", "codex", "gemini", "grok"])
        #expect(providers[0].accounts.first(where: \.isOn)?.id == "main" && providers[0].windows[1].resets != nil)
        #expect(!providers[3].problem.isEmpty && providers[3].windows.isEmpty)
        let harbour = try #require(try await client.projects().first { $0.name == "harbour" }?.repositories[0].models)
        #expect(harbour[.author] == Choice(provider: "codex", name: "gpt-codex", effort: "xhigh") && harbour.chosen == ["author", "spare"])
        #expect(harbour[.author]?.title(in: providers) == "GPT Codex · xhigh")
    }
}

struct UsageTests {
    @Test func asksForAsManyDaysAsAreShown() async throws {
        let week = try await client.usage(days: 7), month = try await client.usage(days: 30)
        #expect(week.sums.calendar.count == 7 && month.sums.calendar.count == 30 && week.sums.tokens < month.sums.tokens)
        #expect(week.sums.of(.model, by: .cost).map(\.cost) == week.sums.models.map(\.cost).sorted(by: >))
    }
}

struct MarkTests {
    @Test(arguments: [("macOS", Machine.Kind.mac), ("Ubuntu", .ubuntu), ("Debian GNU/Linux", .linux), ("Windows", .windows)])
    func aSystemHasItsOwnMark(system: String, kind: Machine.Kind) {
        #expect(Machine.Kind(system) == kind && Tech(kind.rawValue) != nil)
    }
}
