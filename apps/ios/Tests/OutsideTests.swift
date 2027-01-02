import Foundation
import Testing

@testable import Touchstone

struct OutsideTests {
    @Test func aWordAppleAddsLaterIsStillShown() {
        let stop = StoreAppStop(station: .review, standing: .waiting, state: "WAITING_FOR_SOMETHING", version: "", at: nil)
        #expect(String(localized: stop.words) == "Waiting For Something")
    }
}
