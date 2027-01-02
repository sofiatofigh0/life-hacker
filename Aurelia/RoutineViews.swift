import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

// MARK: - Store

/// Every write to the routine goes through here, so the views stay declarative.
enum RoutineStore {
    struct Summary: Equatable {
        var tasks: Int
        var firstDay: Int
        var lastDay: Int
        var span: String { RoutinePlan.span(firstDay: firstDay, lastDay: lastDay) ?? "" }
    }

    @MainActor
    static func summary(context: ModelContext) -> Summary? {
        let count = (try? context.fetchCount(FetchDescriptor<RoutineItemEntity>())) ?? 0
        guard count > 0 else { return nil }
        var first = FetchDescriptor<RoutineItemEntity>(sortBy: [SortDescriptor(\.day)])
        first.fetchLimit = 1
        var last = FetchDescriptor<RoutineItemEntity>(sortBy: [SortDescriptor(\.day, order: .reverse)])
        last.fetchLimit = 1
        guard let a = try? context.fetch(first).first, let b = try? context.fetch(last).first else { return nil }
        return Summary(tasks: count, firstDay: a.day, lastDay: b.day)
    }

    /// Replaces the whole plan with `items`. Check marks are left alone: they
    /// are keyed by task, so every task that survives an edit stays checked,
    /// and a mark whose task is gone simply matches nothing.
    @MainActor
    static func replace(with items: [RoutineItem], context: ModelContext) throws {
        try context.delete(model: RoutineItemEntity.self)
        for item in items { context.insert(RoutineItemEntity(item)) }
        try context.save()
    }

    @MainActor
    static func removeAll(context: ModelContext) throws {
        try context.delete(model: RoutineItemEntity.self)
        try context.delete(model: RoutineCheckEntity.self)
        try context.save()
    }

    @MainActor
    static func toggle(_ item: RoutineItem, checks: [RoutineCheckEntity], context: ModelContext) {
        if let existing = checks.first(where: { $0.key == item.key }) {
            context.delete(existing)
        } else {
            context.insert(RoutineCheckEntity(key: item.key, day: item.day))
        }
        try? context.save()
    }

    static func label(for day: Int) -> String {
        RoutineDay.date(for: day)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? String(day)
    }
}

enum RoutineImportError: LocalizedError {
    case unreadable
    var errorDescription: String? { "The file is not readable as text. Export it from your spreadsheet as CSV (UTF-8)." }
}

// MARK: - Today card

/// The routine as one Today checklist row: progress and the next task.
/// Hidden when no routine covers today or any later day.
struct RoutineSummaryCard: View {
    private let day: Int
    @Query private var items: [RoutineItemEntity]
    @Query private var checks: [RoutineCheckEntity]
    @Query private var upcoming: [RoutineItemEntity]

    init(date: Date) {
        let day = RoutineDay.number(for: date)
        self.day = day
        _items = Query(filter: #Predicate<RoutineItemEntity> { $0.day == day }, sort: \.order)
        _checks = Query(filter: #Predicate<RoutineCheckEntity> { $0.day == day })
        var next = FetchDescriptor<RoutineItemEntity>(predicate: #Predicate { $0.day > day }, sortBy: [SortDescriptor(\.day)])
        next.fetchLimit = 1
        _upcoming = Query(next)
    }

    var body: some View {
        if !items.isEmpty {
            let values = items.map(\.value)
            let checked = Set(checks.map(\.key))
            let progress = RoutinePlan.progress(values, checked: checked)
            NavigationLink { RoutineDayView(day: day) } label: {
                WellnessCard {
                    ChecklistRow(title: "Routine", detail: detail(progress, next: RoutinePlan.next(values, checked: checked)),
                                 done: progress.isComplete, icon: "checklist")
                }
            }
            .buttonStyle(.plain)
        } else if let first = upcoming.first {
            NavigationLink { RoutineDayView(day: first.day) } label: {
                WellnessCard {
                    ChecklistRow(title: "Routine", detail: "Starts \(RoutineStore.label(for: first.day))", done: false, icon: "checklist")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(_ progress: RoutineProgress, next: RoutineItem?) -> String {
        let count = "\(progress.done) of \(progress.total) done"
        guard let next else { return count }
        return "\(count) · Next: \(next.title)"
    }
}

// MARK: - A day's checklist

/// One day of the plan, with arrows to move between days.
struct RoutineDayView: View {
    @State private var day: Int

    init(day: Int) { _day = State(initialValue: day) }

    private var date: Date { RoutineDay.date(for: day) ?? .now }

    var body: some View {
        RoutineDayList(day: day)
            .id(day)
            .navigationTitle(RoutineStore.label(for: day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous day")
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next day")
                }
            }
    }

    private func shift(_ days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: date) { day = RoutineDay.number(for: next) }
    }
}

private struct RoutineDayList: View {
    @Environment(\.modelContext) private var context
    @Query private var items: [RoutineItemEntity]
    @Query private var checks: [RoutineCheckEntity]
    @State private var expanded: Set<String> = []

    init(day: Int) {
        _items = Query(filter: #Predicate<RoutineItemEntity> { $0.day == day }, sort: \.order)
        _checks = Query(filter: #Predicate<RoutineCheckEntity> { $0.day == day })
    }

    var body: some View {
        let values = items.map(\.value)
        let checked = Set(checks.map(\.key))
        List {
            if values.isEmpty {
                ContentUnavailableView("Nothing planned", systemImage: "checklist",
                                       description: Text("There is no routine for this day. Import one in Settings → Routine."))
            } else {
                let progress = RoutinePlan.progress(values, checked: checked)
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(progress.done) of \(progress.total) done").font(.headline)
                        SwiftUI.ProgressView(value: progress.fraction).tint(.sage)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(RoutinePlan.sections(values), id: \.timeOfDay) { section in
                    Section(section.timeOfDay) {
                        ForEach(section.items, id: \.key) { item in
                            RoutineRow(item: item, done: checked.contains(item.key), expanded: expanded.contains(item.key),
                                       toggle: { RoutineStore.toggle(item, checks: checks, context: context) },
                                       expand: { toggleExpanded(item.key) })
                        }
                    }
                }
            }
        }
    }

    private func toggleExpanded(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }
}

/// The circle checks the task off; tapping the text shows the full notes.
private struct RoutineRow: View {
    let item: RoutineItem
    let done: Bool
    let expanded: Bool
    let toggle: () -> Void
    let expand: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: toggle) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(done ? Color.sage : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(item.title)
            .accessibilityValue(done ? "Done" : "Not done")

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(done ? Color.secondary : Color.primary)
                if !item.category.isEmpty {
                    Text(item.category.uppercased())
                        .font(.caption2.weight(.semibold)).tracking(1)
                        .foregroundStyle(.sage)
                }
                if !item.notes.isEmpty {
                    Text(item.notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: expand)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(expanded ? "Shortens the notes" : "Shows the full notes")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Calendar day detail

/// A "Routine" section for the calendar's day detail. Empty when no plan covers the day.
struct RoutineDaySection: View {
    private let day: Int
    @Query private var items: [RoutineItemEntity]
    @Query private var checks: [RoutineCheckEntity]

    init(date: Date) {
        let day = RoutineDay.number(for: date)
        self.day = day
        _items = Query(filter: #Predicate<RoutineItemEntity> { $0.day == day })
        _checks = Query(filter: #Predicate<RoutineCheckEntity> { $0.day == day })
    }

    var body: some View {
        if !items.isEmpty {
            let progress = RoutinePlan.progress(items.map(\.value), checked: Set(checks.map(\.key)))
            Section("Routine") {
                NavigationLink { RoutineDayView(day: day) } label: {
                    HStack {
                        Text("\(progress.done) of \(progress.total) done")
                        Spacer()
                        if progress.isComplete { Image(systemName: "checkmark.circle.fill").foregroundStyle(.sage) }
                    }
                }
            }
        }
    }
}

// MARK: - Settings

/// Import, replace, or remove the routine.
struct RoutineSettingsSection: View {
    @Environment(\.modelContext) private var context
    @State private var demo = DemoModeController.shared
    @State private var summary: RoutineStore.Summary?
    @State private var importing = false
    @State private var confirmRemove = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Section {
            if let summary {
                LabeledContent("Tasks", value: summary.tasks.formatted())
                LabeledContent("Dates", value: summary.span)
                Button { importing = true } label: { Label("Replace from CSV", systemImage: "square.and.arrow.down") }
                Button("Remove routine", role: .destructive) { confirmRemove = true }
            } else {
                Button { importing = true } label: { Label("Import routine (CSV)", systemImage: "square.and.arrow.down") }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(failed ? Color.red : Color.secondary)
            }
        } header: {
            Text("Routine")
        } footer: {
            Text(demo.isEnabled
                 ? "Demo mode is on, so an import goes into the throwaway demo store and disappears when demo mode is turned off."
                 : "Columns: date, category, time_of_day, title, notes, with dates as YYYY-MM-DD. Replacing keeps the check marks of tasks whose date, category, time and title are unchanged. The routine stays on this device.")
        }
        .task { summary = RoutineStore.summary(context: context) }
        // A UIKit picker in a sheet, not `.fileImporter`: Settings already has a
        // `.fileImporter` for restoring backups, and SwiftUI honours only one of
        // those in a view tree, so a second one would silently never open.
        .sheet(isPresented: $importing) {
            CSVDocumentPicker { url in
                importing = false
                if let url { load(.success(url)) }
            }
            .ignoresSafeArea()
        }
        .confirmationDialog("Remove the routine?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove routine and check marks", role: .destructive) { remove() }
        } message: {
            Text("Workouts, food, and your other logs are not affected.")
        }
    }

    private func load(_ result: Result<URL, Error>) {
        failed = false
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
                throw RoutineImportError.unreadable
            }
            let items = try RoutineCSV.parse(text)
            try RoutineStore.replace(with: items, context: context)
            summary = RoutineStore.summary(context: context)
            let days = Set(items.map(\.day)).count
            message = "Imported \(items.count.formatted()) tasks over \(days) day\(days == 1 ? "" : "s")."
        } catch {
            failed = true
            message = "Could not import: \(error.localizedDescription)"
        }
    }

    private func remove() {
        do {
            try RoutineStore.removeAll(context: context)
            summary = nil
            failed = false
            message = "Routine removed."
        } catch {
            failed = true
            message = "Could not remove the routine: \(error.localizedDescription)"
        }
    }
}

/// Picks one CSV or text file from Files. Calls back with nil on cancel.
private struct CSVDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.commaSeparatedText, .plainText, .text], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL?) -> Void
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onPick(nil) }
    }
}
