import Foundation
import XCTest
@testable import Parrocchettami

final class MarkdownFormattingTests: XCTestCase {
    func testBoldWrapsAndUnwrapsSelection() {
        let wrapped = MarkdownFormatting.toggling(
            .bold,
            in: "hello world",
            selection: NSRange(location: 0, length: 5)
        )
        XCTAssertEqual(wrapped?.text, "**hello** world")
        XCTAssertEqual(wrapped?.selection, NSRange(location: 2, length: 5))

        let unwrapped = MarkdownFormatting.toggling(
            .bold,
            in: wrapped!.text,
            selection: wrapped!.selection
        )
        XCTAssertEqual(unwrapped?.text, "hello world")
        XCTAssertEqual(unwrapped?.selection, NSRange(location: 0, length: 5))
    }

    func testItalicAtCaretInsertsPairedMarkers() {
        let result = MarkdownFormatting.toggling(
            .italic,
            in: "hello",
            selection: NSRange(location: 5, length: 0)
        )
        XCTAssertEqual(result?.text, "hello__")
        XCTAssertEqual(result?.selection, NSRange(location: 6, length: 0))
    }

    func testInvalidSelectionIsRejected() {
        XCTAssertNil(
            MarkdownFormatting.toggling(
                .bold,
                in: "hello",
                selection: NSRange(location: 20, length: 1)
            )
        )
    }
}
