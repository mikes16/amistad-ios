import XCTest
@testable import AmistadCore

// Pasó de AmistadAPITests: CalendarDay ahora vive en AmistadCore.
final class ValueTests: XCTestCase {
    func testCalendarDay() {
        let day = CalendarDay(iso: "2026-12-07")
        XCTAssertEqual(day, CalendarDay(year: 2026, month: 12, day: 7))
        XCTAssertEqual(day?.iso, "2026-12-07")
        XCTAssertNil(CalendarDay(iso: "hoy"))
        XCTAssertLessThan(CalendarDay(year: 2026, month: 12, day: 7), CalendarDay(year: 2027, month: 1, day: 1))
    }
}
