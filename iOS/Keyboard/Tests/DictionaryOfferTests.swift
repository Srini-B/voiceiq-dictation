import UIKit
import XCTest

/// The "Add copied text to Dictionary" offer: shown on the appearance after a
/// copy, gone once the user types, moves on, or the keyboard goes, and not
/// offered again for that copy.
@MainActor
final class DictionaryOfferTests: XCTestCase {
    private func appearAfterCopy(in field: HostField) -> DictionaryOffer {
        UIPasteboard.general.string = "Kubernetes"
        let offer = DictionaryOffer()
        offer.appeared(hasFullAccess: true)
        field.hostDid { _ in }
        offer.hostChanged(field)
        offer.shown(in: field)
        return offer
    }

    func testTypingEndsTheCopyOffer() {
        let field = HostField("Hi ")
        let offer = appearAfterCopy(in: field)
        XCTAssertEqual(offer.offer(selection: ""), .copied)
        // The host reporting the field as it was says nothing.
        field.hostDid { _ in }
        offer.hostChanged(field)
        XCTAssertEqual(offer.offer(selection: ""), .copied)

        offer.willEdit()
        XCTAssertNil(offer.offer(selection: ""))
        offer.appeared(hasFullAccess: true)
        XCTAssertNil(offer.offer(selection: ""), "the same copy is offered once")
    }

    func testMovingOnEndsTheCopyOffer() {
        let field = HostField("Hi there")
        let offer = appearAfterCopy(in: field)
        field.hostDid { $0.scriptMovesCursor(to: 2) }
        offer.hostChanged(field)
        XCTAssertNil(offer.offer(selection: ""))

        // A new copy is offered again, and a selection still is.
        let other = HostField("Hi there")
        let next = appearAfterCopy(in: other)
        XCTAssertEqual(next.offer(selection: ""), .copied)
        XCTAssertEqual(next.offer(selection: "Sharon"), .selection("Sharon", saved: false))
    }
}
