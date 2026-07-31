import XCTest
@testable import Parrocchettami

final class TranscriptSearchTests: XCTestCase {
    func testMatchCountIgnoresCaseAndDiacritics() {
        XCTAssertEqual(
            TranscriptSearch.matchCount(in: "Cafe cafe CAFÉ", query: " café "),
            3
        )
    }

    func testMatchCountIgnoresEmptyQueries() {
        XCTAssertEqual(TranscriptSearch.matchCount(in: "Hello", query: ""), 0)
        XCTAssertEqual(TranscriptSearch.matchCount(in: "Hello", query: "   "), 0)
    }

    func testMatchCountDoesNotCountOverlappingMatches() {
        XCTAssertEqual(TranscriptSearch.matchCount(in: "aaaa", query: "aa"), 2)
    }

    func testNavigationWrapsInBothDirections() {
        var navigation = TranscriptSearchNavigation()
        navigation.updateMatchCount(3)

        XCTAssertEqual(navigation.currentIndex, 0)
        XCTAssertEqual(navigation.positionLabel, "1 of 3")

        navigation.move(.previous)
        XCTAssertEqual(navigation.currentIndex, 2)
        XCTAssertEqual(navigation.positionLabel, "3 of 3")

        navigation.move(.next)
        XCTAssertEqual(navigation.currentIndex, 0)
    }

    func testNavigationClampsWhenResultsShrinkAndClearsWhenEmpty() {
        var navigation = TranscriptSearchNavigation()
        navigation.updateMatchCount(4)
        navigation.move(.next)
        navigation.move(.next)
        navigation.move(.next)
        XCTAssertEqual(navigation.currentIndex, 3)

        navigation.updateMatchCount(2)
        XCTAssertEqual(navigation.currentIndex, 1)

        navigation.updateMatchCount(0)
        XCTAssertNil(navigation.currentIndex)
        XCTAssertEqual(navigation.positionLabel, "No matches")
    }
}
