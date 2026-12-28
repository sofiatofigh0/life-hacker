import XCTest
@testable import WellnessCore

final class RoutineTests: XCTestCase {
    private let header = "date,category,time_of_day,title,notes\n"

    // MARK: CSV

    func testParsesQuotedCommasQuotesAndUnicode() throws {
        let csv = header + """
        2027-01-01,Diet,Breakfast,Herbed skillet,"130 g turkey, ½ cup carrots — weights cooked."
        2027-01-01,Oral care,Morning,Brush,"Say ""ahh"" · 2 min"
        """
        let items = try RoutineCSV.parse(csv)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].notes, "130 g turkey, ½ cup carrots — weights cooked.")
        XCTAssertEqual(items[1].notes, "Say \"ahh\" · 2 min")
        XCTAssertEqual(items[0].day, 20270101)
        XCTAssertEqual(items.map(\.order), [0, 1])
    }

    func testCRLFAndByteOrderMarkAndBlankLines() throws {
        let csv = "\u{FEFF}date,category,time_of_day,title,notes\r\n2027-01-01,A,Morning,One,x\r\n\r\n2027-01-02,A,Morning,Two,\"y\"\r\n"
        let items = try RoutineCSV.parse(csv)
        XCTAssertEqual(items.map(\.title), ["One", "Two"])
        XCTAssertEqual(items.map(\.day), [20270101, 20270102])
        XCTAssertEqual(items[1].order, 0, "order restarts on each day")
    }

    func testQuotedLineBreakStaysInsideTheField() throws {
        let items = try RoutineCSV.parse(header + "2027-01-01,A,Morning,One,\"line one\nline two\"\n2027-01-01,A,Evening,Two,z")
        XCTAssertEqual(items[0].notes, "line one\nline two")
        XCTAssertEqual(items.count, 2)
    }

    func testColumnsInAnyOrderAndExtraColumnsIgnored() throws {
        let items = try RoutineCSV.parse("Title,Notes,DATE,extra,time_of_day,category\nWalk,30 min,2027-03-04,?,Flexible,Cardio")
        XCTAssertEqual(items, [RoutineItem(day: 20270304, order: 0, category: "Cardio", timeOfDay: "Flexible", title: "Walk", notes: "30 min")])
    }

    func testMissingColumnsAreNamed() {
        XCTAssertThrowsError(try RoutineCSV.parse("date,title\n2027-01-01,x")) { error in
            XCTAssertEqual(error as? RoutineCSVError, .missingColumns(["category", "time_of_day", "notes"]))
        }
    }

    func testBadDateReportsTheLine() {
        XCTAssertThrowsError(try RoutineCSV.parse(header + "2027-01-01,A,Morning,Ok,\n2027-02-30,A,Morning,Bad,")) { error in
            XCTAssertEqual(error as? RoutineCSVError, .badDate(line: 3, value: "2027-02-30"))
        }
        XCTAssertThrowsError(try RoutineCSV.parse(header + "1/2/2027,A,Morning,Bad,"))
    }

    func testUnterminatedQuoteAndMissingTitleAndEmpty() {
        XCTAssertThrowsError(try RoutineCSV.parse(header + "2027-01-01,A,Morning,T,\"open")) { error in
            XCTAssertEqual(error as? RoutineCSVError, .unterminatedQuote(line: 2))
        }
        XCTAssertThrowsError(try RoutineCSV.parse(header + "2027-01-01,A,Morning, ,n")) { error in
            XCTAssertEqual(error as? RoutineCSVError, .missingTitle(line: 2))
        }
        XCTAssertThrowsError(try RoutineCSV.parse(header)) { error in
            XCTAssertEqual(error as? RoutineCSVError, .empty)
        }
    }

    func testRepeatedTaskInOneSlotGetsItsOwnKey() throws {
        let items = try RoutineCSV.parse(header + "2027-01-01,A,Morning,Stretch,\n2027-01-01,A,Morning,Stretch,")
        XCTAssertEqual(items.map(\.title), ["Stretch", "Stretch (2)"])
        XCTAssertNotEqual(items[0].key, items[1].key)
    }

    // MARK: Keys and days

    func testKeyIgnoresRowPositionSoReimportsKeepChecks() {
        let a = RoutineItem(day: 20270101, order: 3, category: "Oral care", timeOfDay: "Morning", title: "Brush", notes: "old")
        let b = RoutineItem(day: 20270101, order: 7, category: "Oral care", timeOfDay: "Morning", title: "Brush", notes: "new")
        XCTAssertEqual(a.key, b.key)
    }

    func testDayNumbersRoundTripInAnyTimeZone() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!
        let date = RoutineDay.date(for: 20270430, calendar: cal)!
        XCTAssertEqual(RoutineDay.number(for: date, calendar: cal), 20270430)
        XCTAssertEqual(RoutineDay.number(fromISO: "2028-02-29"), 20280229)
        XCTAssertNil(RoutineDay.number(fromISO: "2027-02-29"))
        XCTAssertNil(RoutineDay.number(fromISO: "2027-1-01"))
    }

    // MARK: Ordering and progress

    private func item(_ order: Int, _ slot: String, _ title: String) -> RoutineItem {
        RoutineItem(day: 20270101, order: order, category: "C", timeOfDay: slot, title: title, notes: "")
    }

    func testKnownSlotsFollowTheDayEvenWhenTheFileDoesNot() {
        // The 2027 plan lists Bedtime before Evening on most days.
        let items = [item(0, "Morning", "a"), item(1, "Bedtime", "b"), item(2, "Evening", "c"), item(3, "Bedtime", "d")]
        let sections = RoutinePlan.sections(items)
        XCTAssertEqual(sections.map(\.timeOfDay), ["Morning", "Evening", "Bedtime"])
        XCTAssertEqual(sections[2].items.map(\.title), ["b", "d"])
    }

    func testUnknownSlotStaysAfterTheKnownSlotBeforeIt() {
        let items = [item(0, "Morning", "a"), item(1, "Post-commute", "b"), item(2, "Lunch", "c"), item(3, "On waking", "d")]
        XCTAssertEqual(RoutinePlan.sections(items).map(\.timeOfDay), ["On waking", "Morning", "Post-commute", "Lunch"])
    }

    func testProgressAndNext() {
        let items = [item(0, "Evening", "late"), item(1, "Morning", "early"), item(2, "Lunch", "noon")]
        var checked: Set<String> = []
        XCTAssertEqual(RoutinePlan.next(items, checked: checked)?.title, "early")
        checked.insert(items[1].key)
        XCTAssertEqual(RoutinePlan.progress(items, checked: checked), RoutineProgress(done: 1, total: 3))
        XCTAssertEqual(RoutinePlan.next(items, checked: checked)?.title, "noon")
        checked.formUnion(items.map(\.key))
        XCTAssertNil(RoutinePlan.next(items, checked: checked))
        XCTAssertTrue(RoutinePlan.progress(items, checked: checked).isComplete)
        XCTAssertFalse(RoutineProgress(done: 0, total: 0).isComplete)
    }

    /// Runs against a real plan when one is supplied, without committing it:
    ///     ROUTINE_CSV=/path/to/plan.csv swift test --filter RoutineTests
    func testRealFileWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ROUTINE_CSV"] else { throw XCTSkip("set ROUTINE_CSV to check a real file") }
        let items = try RoutineCSV.parse(String(contentsOfFile: path, encoding: .utf8))
        XCTAssertFalse(items.isEmpty)
        XCTAssertEqual(Set(items.map(\.key)).count, items.count, "every task needs its own check-mark key")
        let days = Dictionary(grouping: items, by: \.day)
        for (_, dayItems) in days {
            XCTAssertEqual(RoutinePlan.sections(dayItems).flatMap(\.items).count, dayItems.count)
        }
        print("ROUTINE_CSV: \(items.count) items over \(days.count) days, \(days.keys.min()!)–\(days.keys.max()!)")
        print("first day:", RoutinePlan.sections(days[days.keys.min()!]!).map { "\($0.timeOfDay) (\($0.items.count))" }.joined(separator: ", "))
    }
}
