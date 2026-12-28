import Foundation

// MARK: - Routine plan
//
// A routine is a dated daily checklist (skincare, oral care, meals, cardio,
// a check-in…) imported from a CSV file with the columns
//
//     date, category, time_of_day, title, notes
//
// Everything here is platform-independent so the parser and the ordering
// rules are unit-tested on any machine. The app stores the parsed rows in
// SwiftData and keeps check marks separately, keyed by `RoutineItem.key`.

/// One task on one day of the plan.
public struct RoutineItem: Equatable, Hashable, Sendable {
    /// The calendar day as yyyymmdd, e.g. 20270101. An integer rather than a
    /// `Date` so a plan day never shifts with the device's time zone, and so it
    /// sorts and range-compares cheaply in a store query.
    public var day: Int
    /// Position within the day, from the file.
    public var order: Int
    public var category: String
    public var timeOfDay: String
    public var title: String
    public var notes: String

    public init(day: Int, order: Int, category: String, timeOfDay: String, title: String, notes: String) {
        self.day = day; self.order = order; self.category = category
        self.timeOfDay = timeOfDay; self.title = title; self.notes = notes
    }

    /// Identity for check marks. Built from what a person would recognise as
    /// "the same task", not from the row position, so re-importing an edited
    /// file keeps the marks on every task that did not change.
    public var key: String { "\(day)|\(category)|\(timeOfDay)|\(title)" }
}

public enum RoutineCSVError: Error, Equatable, Sendable, LocalizedError {
    case empty
    case missingColumns([String])
    case unterminatedQuote(line: Int)
    case badDate(line: Int, value: String)
    case missingTitle(line: Int)

    public var errorDescription: String? {
        switch self {
        case .empty: return "The file has no rows."
        case .missingColumns(let names): return "Missing column\(names.count == 1 ? "" : "s"): \(names.joined(separator: ", "))."
        case .unterminatedQuote(let line): return "Line \(line) opens a quote that is never closed."
        case .badDate(let line, let value): return "Line \(line): “\(value)” is not a date in YYYY-MM-DD form."
        case .missingTitle(let line): return "Line \(line) has no title."
        }
    }
}

public enum RoutineCSV {
    public static let requiredColumns = ["date", "category", "time_of_day", "title", "notes"]

    /// Parses a whole routine file. Columns may come in any order and extra
    /// columns are ignored; header names are matched case-insensitively.
    /// Blank lines are skipped. Rows keep their file order within each day.
    public static func parse(_ text: String) throws -> [RoutineItem] {
        var rows = try records(text)
        rows.removeAll { $0.row.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let header = rows.first else { throw RoutineCSVError.empty }

        let names = header.row.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var index: [String: Int] = [:]
        for (i, name) in names.enumerated() where index[name] == nil { index[name] = i }
        let missing = requiredColumns.filter { index[$0] == nil }
        guard missing.isEmpty else { throw RoutineCSVError.missingColumns(missing) }

        var orderInDay: [Int: Int] = [:]
        var seen: [String: Int] = [:]
        var items: [RoutineItem] = []
        for (row, line) in rows.dropFirst() {
            func field(_ name: String) -> String {
                let i = index[name]!
                return i < row.count ? row[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            }
            let rawDate = field("date")
            guard let day = RoutineDay.number(fromISO: rawDate) else { throw RoutineCSVError.badDate(line: line, value: rawDate) }
            let title = field("title")
            guard !title.isEmpty else { throw RoutineCSVError.missingTitle(line: line) }

            let order = orderInDay[day, default: 0]
            orderInDay[day] = order + 1
            var item = RoutineItem(day: day, order: order, category: field("category"),
                                   timeOfDay: field("time_of_day"), title: title, notes: field("notes"))
            // Two identical tasks in one slot would share a check mark; number the repeats.
            let count = seen[item.key, default: 0] + 1
            seen[item.key] = count
            if count > 1 { item.title += " (\(count))" }
            items.append(item)
        }
        guard !items.isEmpty else { throw RoutineCSVError.empty }
        return items
    }

    /// RFC 4180 records: commas inside quotes, doubled quotes as a literal
    /// quote, quoted line breaks, and LF, CRLF or CR line endings. Each record
    /// carries the 1-based line it starts on, for error messages.
    ///
    /// Works on unicode scalars, not `Character`s: Swift treats "\r\n" as a
    /// single grapheme, which would hide CRLF line endings from a comparison
    /// with "\n".
    static func records(_ text: String) throws -> [(row: [String], line: Int)] {
        var result: [(row: [String], line: Int)] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        var line = 1, rowLine = 1, quoteLine = 1
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }

        func endField() { row.append(String(field)); field = String.UnicodeScalarView() }
        func endRow() { endField(); result.append((row, rowLine)); row = [] }

        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < scalars.count && scalars[i + 1] == "\"" { field.append("\""); i += 1 }
                    else { inQuotes = false }
                } else {
                    if c == "\n" || (c == "\r" && !(i + 1 < scalars.count && scalars[i + 1] == "\n")) { line += 1 }
                    field.append(c)
                }
            } else if c == "\"" {
                inQuotes = true; quoteLine = line
            } else if c == "," {
                endField()
            } else if c == "\r" || c == "\n" {
                if c == "\r" && i + 1 < scalars.count && scalars[i + 1] == "\n" { i += 1 }
                endRow()
                line += 1; rowLine = line
            } else {
                field.append(c)
            }
            i += 1
        }
        if inQuotes { throw RoutineCSVError.unterminatedQuote(line: quoteLine) }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return result
    }
}

// MARK: - Days

public enum RoutineDay {
    /// yyyymmdd for the calendar day containing `date`.
    public static func number(for date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    /// Midnight at the start of a plan day.
    public static func date(for number: Int, calendar: Calendar = .current) -> Date? {
        var c = DateComponents()
        c.year = number / 10_000; c.month = number / 100 % 100; c.day = number % 100
        return calendar.date(from: c)
    }

    /// "2027-01-01" → 20270101, rejecting impossible dates such as 2027-02-30.
    public static func number(fromISO text: String) -> Int? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "UTC")!
        guard DateComponents(calendar: gregorian, year: y, month: m, day: d).isValidDate(in: gregorian) else { return nil }
        return y * 10_000 + m * 100 + d
    }
}

// MARK: - A day's plan

public struct RoutineSection: Equatable, Sendable {
    public var timeOfDay: String
    public var items: [RoutineItem]
    public init(timeOfDay: String, items: [RoutineItem]) { self.timeOfDay = timeOfDay; self.items = items }
}

public struct RoutineProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int
    public init(done: Int, total: Int) { self.done = done; self.total = total }
    public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    public var isComplete: Bool { total > 0 && done >= total }
}

public enum RoutinePlan {
    /// The usual order of a day. Files are not always consistent (the 2027 plan
    /// lists Bedtime before Evening on most days), so known slots are placed by
    /// this list. A slot it does not know keeps its place in the file, right
    /// after the known slot that precedes it.
    public static let slotOrder = [
        "on waking", "before brushing", "morning", "before meals", "breakfast", "with breakfast",
        "after breakfast", "mid-morning", "lunch", "after meals", "after lunch", "afternoon",
        "flexible", "after any workout", "snack", "dinner", "after dinner", "evening", "bedtime"
    ]

    /// One section per time of day, in day order, items in file order.
    public static func sections(_ items: [RoutineItem]) -> [RoutineSection] {
        var sections: [RoutineSection] = []
        var position: [String: Int] = [:]
        for item in items.sorted(by: { $0.order < $1.order }) {
            if let i = position[item.timeOfDay] { sections[i].items.append(item) }
            else { position[item.timeOfDay] = sections.count; sections.append(.init(timeOfDay: item.timeOfDay, items: [item])) }
        }
        var lastKnown = -1.0
        let ranked = sections.enumerated().map { offset, section -> (Double, Int, RoutineSection) in
            if let known = slotOrder.firstIndex(of: section.timeOfDay.lowercased()) {
                lastKnown = Double(known)
                return (lastKnown, offset, section)
            }
            return (lastKnown + 0.5, offset, section)
        }
        return ranked.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }.map(\.2)
    }

    public static func progress(_ items: [RoutineItem], checked: Set<String>) -> RoutineProgress {
        RoutineProgress(done: items.filter { checked.contains($0.key) }.count, total: items.count)
    }

    /// The first unchecked task in day order.
    public static func next(_ items: [RoutineItem], checked: Set<String>) -> RoutineItem? {
        sections(items).lazy.flatMap(\.items).first { !checked.contains($0.key) }
    }

    /// "Jan 1 – Apr 30, 2027" style span for a set of days, or nil when empty.
    public static func span(firstDay: Int, lastDay: Int, calendar: Calendar = .current) -> String? {
        guard let first = RoutineDay.date(for: firstDay, calendar: calendar),
              let last = RoutineDay.date(for: lastDay, calendar: calendar) else { return nil }
        let sameYear = firstDay / 10_000 == lastDay / 10_000
        let start = first.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        let end = last.formatted(.dateTime.month(.abbreviated).day().year())
        return firstDay == lastDay ? end : "\(start) – \(end)"
    }
}
