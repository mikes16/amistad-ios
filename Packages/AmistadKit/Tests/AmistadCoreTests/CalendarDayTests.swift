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

    func testAgeCountsBirthdaysOnTheDay() {
        let born = CalendarDay(year: 2017, month: 3, day: 12)
        XCTAssertEqual(born.age(on: CalendarDay(year: 2026, month: 3, day: 11)), 8, "Un día antes del cumpleaños")
        XCTAssertEqual(born.age(on: CalendarDay(year: 2026, month: 3, day: 12)), 9, "El día del cumpleaños")
        XCTAssertEqual(born.age(on: CalendarDay(year: 2026, month: 12, day: 8)), 9)
        XCTAssertEqual(born.age(on: CalendarDay(year: 2017, month: 3, day: 12)), 0)
        XCTAssertEqual(born.age(on: CalendarDay(year: 2016, month: 1, day: 1)), 0, "Antes de nacer no hay edad negativa")
        // Nacido un 29 de febrero: cumple el 1 de marzo en un año que no es bisiesto.
        let leap = CalendarDay(year: 2016, month: 2, day: 29)
        XCTAssertEqual(leap.age(on: CalendarDay(year: 2025, month: 2, day: 28)), 8)
        XCTAssertEqual(leap.age(on: CalendarDay(year: 2025, month: 3, day: 1)), 9)
    }

    func testRelationshipTitles() {
        XCTAssertEqual(FamilyMember.Relationship.spouse.title, "Cónyuge")
        XCTAssertEqual(FamilyMember.Relationship.child.title, "Hijo o hija")
        XCTAssertEqual(FamilyMember.Relationship.parent.title, "Papá o mamá")
        XCTAssertEqual(FamilyMember.Relationship.sibling.title, "Hermano o hermana")
        XCTAssertEqual(FamilyMember.Relationship.relative.title, "Familiar")
        XCTAssertNil(FamilyMember.Relationship.founder.title)
        XCTAssertNil(FamilyMember.Relationship.other.title)
        XCTAssertNil(FamilyMember.Relationship.unknown.title)
    }
}
