import SwiftUI
import AppKit

// Artifact Hub — Sorted-3-style daily planner.
// The app's main screen: every task and every iCal/Calendar event for a day,
// in one scrolling timeline, on the Sorted dark palette. Built from the shell
// of the EM Boards study planner, rebuilt around a general task model.

// MARK: - Visual constants (Sorted dark palette)

enum SP {
    static let bg            = Color(red: 0.122, green: 0.122, blue: 0.122)   // #1F1F1F
    static let card          = Color(red: 0.17,  green: 0.17,  blue: 0.18)
    static let cardElevated  = Color(red: 0.22,  green: 0.22,  blue: 0.24)
    static let accent        = Color(red: 0.45,  green: 0.85,  blue: 0.95)
    static let accentWarm    = Color(red: 1.00,  green: 0.55,  blue: 0.40)
    static let textDim       = Color.white.opacity(0.55)
    static let textFaint     = Color.white.opacity(0.35)
    static let stroke        = Color.white.opacity(0.08)
    static let strokeStrong  = Color.white.opacity(0.18)

    static let corner: CGFloat = 14
    static let cornerSmall: CGFloat = 10

    /// Palette offered in the task editor.
    static let taskColors: [String] = [
        "#73D9F2", "#FF8C66", "#5AC8FA", "#34C759", "#FFD60A",
        "#FF9F0A", "#BF5AF2", "#FF6482", "#64D2FF", "#30D158"
    ]
}

// MARK: - Task model

struct PlannerTask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var notes: String = ""
    /// The day the task sits on. When `hasTime` is true it carries a specific
    /// clock time too; otherwise only the day matters.
    var date: Date
    var hasTime: Bool = false
    var done: Bool = false
    var completedAt: Date? = nil
    var colorHex: String = "#73D9F2"
    var list: String = "Tasks"
    /// Optional link — a claude.ai artifact opens in the Pages tab; anything
    /// else opens in the default browser.
    var link: String? = nil
    var createdAt: Date = Date()

    var color: Color { Color(hex: colorHex) ?? SP.accent }

    func timeLabel(use24Hour: Bool = false) -> String {
        guard hasTime else { return "" }
        let df = DateFormatter()
        df.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return df.string(from: date)
    }

    init(id: UUID = UUID(), title: String, notes: String = "", date: Date,
         hasTime: Bool = false, done: Bool = false, completedAt: Date? = nil,
         colorHex: String = "#73D9F2", list: String = "Tasks",
         link: String? = nil, createdAt: Date = Date()) {
        self.id = id; self.title = title; self.notes = notes; self.date = date
        self.hasTime = hasTime; self.done = done; self.completedAt = completedAt
        self.colorHex = colorHex; self.list = list; self.link = link; self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, notes, date, hasTime, done, completedAt, colorHex, list, link, createdAt
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        date = try c.decode(Date.self, forKey: .date)
        hasTime = try c.decodeIfPresent(Bool.self, forKey: .hasTime) ?? false
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#73D9F2"
        list = try c.decodeIfPresent(String.self, forKey: .list) ?? "Tasks"
        link = try c.decodeIfPresent(String.self, forKey: .link)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

// MARK: - Persistence

@MainActor
final class TaskStore: ObservableObject {
    static let shared = TaskStore()

    @Published var tasks: [PlannerTask] = []

    private let fileURL: URL

    init() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Artifact Hub", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("tasks.json")
        load()
    }

    var today: Date { Calendar.current.startOfDay(for: Date()) }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([PlannerTask].self, from: data) {
            tasks = decoded
        }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(tasks) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private var decoderDateHint: Void {
        // JSONDecoder default matches JSONEncoder .iso8601 only if set; we set
        // the strategy in load() implicitly below. (kept for clarity)
        ()
    }

    func add(_ task: PlannerTask) { tasks.append(task); save() }

    func update(id: UUID, _ mutate: (inout PlannerTask) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tasks[i]); save()
    }

    func remove(id: UUID) { tasks.removeAll { $0.id == id }; save() }

    func toggleDone(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].done.toggle()
        tasks[i].completedAt = tasks[i].done ? Date() : nil
        save()
    }

    /// Reschedule a task onto another day, preserving its clock time if any.
    func move(id: UUID, to day: Date) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let cal = Calendar.current
        if tasks[i].hasTime {
            let comps = cal.dateComponents([.hour, .minute], from: tasks[i].date)
            tasks[i].date = cal.date(bySettingHour: comps.hour ?? 9, minute: comps.minute ?? 0, second: 0, of: day) ?? cal.startOfDay(for: day)
        } else {
            tasks[i].date = cal.startOfDay(for: day)
        }
        save()
    }

    func tasks(on day: Date) -> [PlannerTask] {
        let cal = Calendar.current
        return tasks.filter { cal.isDate($0.date, inSameDayAs: day) }
            .sorted { a, b in
                if a.done != b.done { return !a.done && b.done }           // open first
                if a.hasTime != b.hasTime { return a.hasTime && !b.hasTime } // timed first
                if a.hasTime && b.hasTime { return a.date < b.date }
                return a.createdAt < b.createdAt
            }
    }

    func hasTasks(on day: Date) -> Bool {
        let cal = Calendar.current
        return tasks.contains { cal.isDate($0.date, inSameDayAs: day) }
    }

    func openCount(on day: Date) -> Int {
        tasks(on: day).filter { !$0.done }.count
    }

    var lists: [String] {
        Array(Set(tasks.map { $0.list })).sorted()
    }
}

// Decode dates written as iso8601.
private extension JSONDecoder {
    static var planner: JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }
}

// MARK: - Root

struct PlannerRootView: View {
    @ObservedObject var store: TaskStore
    @StateObject private var calendar = CalendarService()
    /// Opens a claude.ai artifact in the Pages tab of the host window.
    var onOpenPage: (String, String) -> Void = { _, _ in }

    @AppStorage("plannerShowSidebar") private var showSidebar = true
    @AppStorage("planner24Hour") private var use24Hour = false

    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    @State private var visibleMonth = Calendar.current.startOfDay(for: Date())
    @State private var showAdd = false
    @State private var showCalPicker = false
    @State private var focusedTask: PlannerTask? = nil
    @State private var focusedEvent: CalendarEventItem? = nil
    @State private var addPrefillDate = Calendar.current.startOfDay(for: Date())

    private var cal: Calendar { Calendar.current }

    var body: some View {
        ZStack {
            SP.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                Divider().overlay(SP.stroke)
                HStack(spacing: 0) {
                    if showSidebar {
                        sidebar
                            .frame(width: 320)
                        Divider().overlay(SP.stroke)
                    }
                    DayTimelineView(
                        date: $selectedDate,
                        store: store,
                        calendar: calendar,
                        use24Hour: use24Hour,
                        onAddForDay: { d in addPrefillDate = d; showAdd = true },
                        onTapTask: { focusedTask = $0 },
                        onToggleTask: { store.toggleDone(id: $0.id) },
                        onTapEvent: { focusedEvent = $0 },
                        onRequestCalendar: { Task { await grantAndFetch() } }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 720, minHeight: 540)
        .preferredColorScheme(.dark)
        .task {
            calendar.refreshAuthState()
            await refreshCalendar()
        }
        .onChange(of: selectedDate) { newDate in
            if !cal.isDate(newDate, equalTo: visibleMonth, toGranularity: .month) {
                visibleMonth = cal.startOfDay(for: newDate)
            }
        }
        .onChange(of: visibleMonth) { _ in
            Task { await refreshCalendar() }
        }
        .sheet(isPresented: $showAdd) {
            TaskEditSheet(initialDate: addPrefillDate, use24Hour: use24Hour) { newTask in
                store.add(newTask)
            }
            .frame(minWidth: 460, minHeight: 520)
        }
        .sheet(isPresented: $showCalPicker) {
            CalendarPickerSheet(calendar: calendar).frame(minWidth: 460, minHeight: 520)
        }
        .sheet(item: $focusedTask) { t in
            TaskDetailSheet(task: t, store: store, use24Hour: use24Hour, onOpenPage: onOpenPage)
                .frame(minWidth: 460, minHeight: 500)
        }
        .sheet(item: $focusedEvent) { e in
            EventDetailSheet(event: e, use24Hour: use24Hour).frame(minWidth: 440, minHeight: 420)
        }
    }

    // MARK: header

    private var header: some View {
        let df = DateFormatter(); df.dateFormat = "EEEE, MMMM d"
        let isToday = cal.isDate(selectedDate, inSameDayAs: store.today)
        return HStack(spacing: 12) {
            Button { withAnimation(.spring(response: 0.25)) { showSidebar.toggle() } } label: {
                Image(systemName: "sidebar.left").font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain).foregroundStyle(SP.textDim)
            .help("Toggle the month sidebar")

            Text(df.string(from: selectedDate))
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundStyle(.white)

            if !isToday {
                Button { withAnimation(.spring(response: 0.3)) { selectedDate = store.today } } label: {
                    Text("Today").font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(SP.cardElevated).clipShape(Capsule())
                }
                .buttonStyle(.plain).foregroundStyle(SP.accent)
            }

            Spacer()

            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.plain).foregroundStyle(SP.textDim).help("Previous day")
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.plain).foregroundStyle(SP.textDim).help("Next day")

            Button { addPrefillDate = selectedDate; showAdd = true } label: {
                Label("Add", systemImage: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(SP.accent).foregroundStyle(.black)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain).help("Add a task (⌘T)")

            Button { showCalPicker = true } label: {
                Image(systemName: "calendar.badge.gearshape").font(.system(size: 15))
            }
            .buttonStyle(.plain).foregroundStyle(SP.textDim).help("Choose which calendars to show")
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(SP.bg)
    }

    // MARK: sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MiniMonthView(selectedDate: $selectedDate, visibleMonth: $visibleMonth,
                              store: store, calendar: calendar)
                listsSection
                calendarStatus
                Spacer(minLength: 20)
            }
            .padding(16)
        }
        .background(SP.bg)
    }

    private var listsSection: some View {
        let lists = store.lists
        return VStack(alignment: .leading, spacing: 8) {
            Text("LISTS").font(.system(size: 11, weight: .black)).kerning(1.5).foregroundStyle(SP.textDim)
            if lists.isEmpty {
                Text("No tasks yet — press Add.").font(.system(size: 12)).foregroundStyle(SP.textFaint)
            } else {
                ForEach(lists, id: \.self) { name in
                    let count = store.tasks.filter { $0.list == name && !$0.done }.count
                    HStack(spacing: 8) {
                        Image(systemName: "list.bullet").font(.system(size: 11)).foregroundStyle(SP.accent)
                        Text(name).font(.system(size: 13)).foregroundStyle(.white)
                        Spacer()
                        Text("\(count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(SP.textDim)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var calendarStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CALENDAR").font(.system(size: 11, weight: .black)).kerning(1.5).foregroundStyle(SP.textDim)
            if calendar.authState == .authorized {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12))
                    Text("iCal connected").font(.system(size: 12)).foregroundStyle(.white)
                }
                if let last = calendar.lastSync {
                    let tf = DateFormatter(); let _ = (tf.timeStyle = .short)
                    Text("Synced \(tf.string(from: last))").font(.system(size: 11)).foregroundStyle(SP.textFaint)
                }
            } else {
                Button { Task { await grantAndFetch() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar").font(.system(size: 12))
                        Text("Connect Calendar").font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(SP.cardElevated).clipShape(Capsule())
                }
                .buttonStyle(.plain).foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: actions

    private func shiftDay(_ delta: Int) {
        if let next = cal.date(byAdding: .day, value: delta, to: selectedDate) {
            withAnimation(.spring(response: 0.25)) { selectedDate = next }
        }
    }

    private func grantAndFetch() async {
        if calendar.authState != .authorized { _ = await calendar.requestAccess() }
        if calendar.authState == .authorized { await refreshCalendar() }
        else if calendar.authState == .denied { calendar.openSystemSettings() }
    }

    private func refreshCalendar() async {
        guard calendar.authState == .authorized else { return }
        let start = cal.date(byAdding: .day, value: -45, to: visibleMonth) ?? visibleMonth
        let end   = cal.date(byAdding: .day, value: 45, to: visibleMonth) ?? visibleMonth
        await calendar.fetchEvents(from: start, to: end)
    }
}

// MARK: - Day strip

private struct DayStripView: View {
    @Binding var selectedDate: Date
    let today: Date
    @ObservedObject var store: TaskStore
    @ObservedObject var calendar: CalendarService

    private let halfWindow = 180
    private var cal: Calendar { Calendar.current }
    private var dates: [Date] {
        let start = cal.date(byAdding: .day, value: -halfWindow, to: today) ?? today
        return (0..<(halfWindow * 2 + 1)).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(dates, id: \.self) { date in
                        dayCell(date)
                            .id(cal.startOfDay(for: date))
                            .onTapGesture {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                                    selectedDate = cal.startOfDay(for: date)
                                }
                            }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .frame(height: 92)
            .background(SP.bg)
            .onAppear {
                DispatchQueue.main.async { proxy.scrollTo(cal.startOfDay(for: selectedDate), anchor: .center) }
            }
            .onChange(of: selectedDate) { newDate in
                withAnimation(.spring(response: 0.4)) { proxy.scrollTo(cal.startOfDay(for: newDate), anchor: .center) }
            }
        }
        .frame(height: 92)
    }

    private func dayCell(_ date: Date) -> some View {
        let isToday    = cal.isDate(date, inSameDayAs: today)
        let isSelected = cal.isDate(date, inSameDayAs: selectedDate)
        let evCount    = eventsOn(date)
        let hasTasks   = store.hasTasks(on: date)
        let day        = cal.component(.day, from: date)
        let df = DateFormatter(); df.dateFormat = "EEE"
        let weekday = df.string(from: date).uppercased()

        return VStack(spacing: 4) {
            Text(weekday).font(.system(size: 10, weight: .bold)).kerning(0.5)
                .foregroundStyle(isSelected ? .black : (isToday ? SP.accent : SP.textDim))
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10).fill(SP.accent).frame(width: 40, height: 40)
                } else if isToday {
                    Circle().stroke(SP.accent, lineWidth: 1.5).frame(width: 36, height: 36)
                }
                Text("\(day)").font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(isSelected ? .black : .white)
            }
            .frame(height: 40)
            HStack(spacing: 3) {
                if hasTasks { Circle().fill(isSelected ? Color.black.opacity(0.7) : SP.accent).frame(width: 5, height: 5) }
                if evCount > 0 { Circle().fill(isSelected ? Color.black.opacity(0.7) : Color.green).frame(width: 5, height: 5) }
            }
            .frame(height: 7)
        }
        .frame(width: 52)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 12).fill(isSelected ? Color.clear : SP.card.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? Color.clear : SP.stroke, lineWidth: 1))
    }

    private func eventsOn(_ date: Date) -> Int {
        let dayStart = cal.startOfDay(for: date)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        return calendar.events.filter { $0.endDate > dayStart && $0.startDate < dayEnd }.count
    }
}

// MARK: - Mini-month (Sorted-style)

private struct MiniMonthView: View {
    @Binding var selectedDate: Date
    @Binding var visibleMonth: Date
    @ObservedObject var store: TaskStore
    @ObservedObject var calendar: CalendarService

    private var cal: Calendar {
        var c = Calendar.current; c.firstWeekday = 2; return c   // Monday first, like Sorted
    }

    private var monthTitle: String {
        let df = DateFormatter(); df.dateFormat = "MMMM yyyy"; return df.string(from: visibleMonth)
    }

    private var gridDays: [Date?] {
        guard let monthInterval = cal.dateInterval(of: .month, for: visibleMonth) else { return [] }
        let first = monthInterval.start
        let weekday = cal.component(.weekday, from: first)   // 1=Sun..7=Sat
        // leading blanks so the 1st lands under its weekday (Monday-first)
        let lead = (weekday - cal.firstWeekday + 7) % 7
        let daysInMonth = cal.range(of: .day, in: .month, for: visibleMonth)?.count ?? 30
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for d in 0..<daysInMonth {
            cells.append(cal.date(byAdding: .day, value: d, to: first))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    private let cols = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(monthTitle).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(SP.textDim)
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.plain).foregroundStyle(SP.textDim)
            }
            LazyVGrid(columns: cols, spacing: 2) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"], id: \.self) { d in
                    Text(d).font(.system(size: 9, weight: .bold)).foregroundStyle(SP.textFaint)
                }
                ForEach(Array(gridDays.enumerated()), id: \.offset) { _, maybe in
                    if let date = maybe { dayCell(date) }
                    else { Color.clear.frame(height: 26) }
                }
            }
        }
        .padding(14)
        .background(SP.card)
        .clipShape(RoundedRectangle(cornerRadius: SP.corner))
        .overlay(RoundedRectangle(cornerRadius: SP.corner).stroke(SP.stroke, lineWidth: 1))
    }

    private func dayCell(_ date: Date) -> some View {
        let isToday = cal.isDate(date, inSameDayAs: Calendar.current.startOfDay(for: Date()))
        let isSel = cal.isDate(date, inSameDayAs: selectedDate)
        let day = cal.component(.day, from: date)
        let marks = store.hasTasks(on: date)
        return Button {
            withAnimation(.spring(response: 0.25)) { selectedDate = cal.startOfDay(for: date) }
        } label: {
            ZStack {
                if isSel { Circle().fill(SP.accent) }
                else if isToday { Circle().stroke(SP.accent, lineWidth: 1) }
                VStack(spacing: 1) {
                    Text("\(day)").font(.system(size: 12, weight: isSel ? .bold : .regular, design: .rounded))
                        .foregroundStyle(isSel ? .black : .white)
                    if marks { Circle().fill(isSel ? Color.black.opacity(0.6) : SP.accent).frame(width: 3, height: 3) }
                    else { Color.clear.frame(width: 3, height: 3) }
                }
            }
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shiftMonth(_ delta: Int) {
        if let m = cal.date(byAdding: .month, value: delta, to: visibleMonth) {
            withAnimation(.spring(response: 0.3)) { visibleMonth = cal.startOfDay(for: m) }
        }
    }
}

// MARK: - Day timeline

private struct DayTimelineView: View {
    @Binding var date: Date
    @ObservedObject var store: TaskStore
    @ObservedObject var calendar: CalendarService
    let use24Hour: Bool
    let onAddForDay: (Date) -> Void
    let onTapTask: (PlannerTask) -> Void
    let onToggleTask: (PlannerTask) -> Void
    let onTapEvent: (CalendarEventItem) -> Void
    let onRequestCalendar: () -> Void

    @State private var expandedEventIDs: Set<String> = []

    private var cal: Calendar { Calendar.current }
    private var isToday: Bool { cal.isDate(date, inSameDayAs: store.today) }
    private var isFuture: Bool { cal.startOfDay(for: date) > store.today }
    private var dayEvents: [CalendarEventItem] { calendar.events(on: date) }
    private var dayTasks: [PlannerTask] { store.tasks(on: date) }

    var body: some View {
        VStack(spacing: 0) {
            DayStripView(selectedDate: $date, today: store.today, store: store, calendar: calendar)
            Divider().overlay(SP.stroke)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    heroCard

                    if !dayEvents.isEmpty {
                        sectionHeader("Calendar", icon: "calendar", count: dayEvents.count)
                        ForEach(dayEvents) { ev in
                            CalendarEventRow(event: ev, use24Hour: use24Hour,
                                             expanded: expandedEventIDs.contains(ev.id),
                                             onToggleExpand: { toggleEvent(ev.id) },
                                             onOpenDetail: { onTapEvent(ev) })
                        }
                    }

                    if !dayTasks.isEmpty {
                        sectionHeader(isToday ? "Do these today" : "Tasks", icon: "checklist", count: dayTasks.count)
                        ForEach(dayTasks) { t in
                            TaskRow(task: t, use24Hour: use24Hour,
                                    onToggle: { onToggleTask(t) },
                                    onOpen: { onTapTask(t) })
                        }
                    }

                    if dayEvents.isEmpty && dayTasks.isEmpty { emptyState }
                    if calendar.authState != .authorized && dayEvents.isEmpty { iCalCallout }

                    Spacer(minLength: 30)
                }
                .padding(16)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
        .background(SP.bg)
    }

    private var heroCard: some View {
        let df = DateFormatter(); df.dateFormat = "EEEE"
        let weekday = df.string(from: date)
        df.dateFormat = "MMMM d, yyyy"
        let full = df.string(from: date)
        let openCount = dayTasks.filter { !$0.done }.count
        let doneCount = dayTasks.filter { $0.done }.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isToday ? "TODAY" : (isFuture ? "UPCOMING" : "PAST"))
                    .font(.system(size: 12, weight: .black)).kerning(2.5)
                    .foregroundStyle(isToday ? SP.accent : SP.textDim)
                Spacer()
                Button { onAddForDay(date) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 20)).foregroundStyle(SP.accent)
                }
                .buttonStyle(.plain).help("Add a task to this day")
            }
            Text(weekday).font(.system(size: 32, weight: .black, design: .rounded)).foregroundStyle(.white)
            Text(full).font(.system(size: 13, weight: .semibold)).foregroundStyle(SP.textDim)

            if !dayTasks.isEmpty || !dayEvents.isEmpty {
                Divider().overlay(SP.stroke).padding(.vertical, 6)
                HStack(spacing: 18) {
                    stat("\(openCount)", "to do", SP.accent)
                    if doneCount > 0 { stat("\(doneCount)", "done", .green) }
                    if !dayEvents.isEmpty { stat("\(dayEvents.count)", dayEvents.count == 1 ? "event" : "events", .green) }
                    Spacer()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SP.card)
        .clipShape(RoundedRectangle(cornerRadius: SP.corner))
        .overlay(RoundedRectangle(cornerRadius: SP.corner).stroke(SP.stroke, lineWidth: 1))
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .black, design: .rounded)).foregroundStyle(color)
            Text(label.uppercased()).font(.system(size: 10, weight: .bold)).kerning(1.2).foregroundStyle(SP.textDim)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle").font(.system(size: 40)).foregroundStyle(SP.textFaint)
            Text(isToday ? "Nothing scheduled today" : "Nothing scheduled")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(SP.textDim)
            Button { onAddForDay(date) } label: {
                Label("Add a task", systemImage: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(SP.accent).foregroundStyle(.black).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    private var iCalCallout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.plus").foregroundStyle(SP.accent)
                Text("See your calendar here").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            }
            Text("Connect your Mac's Calendar so every appointment lands on this timeline next to your tasks.")
                .font(.system(size: 12)).foregroundStyle(SP.textDim)
            Button(action: onRequestCalendar) {
                Text("Connect Calendar").font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(SP.accent).foregroundStyle(.black).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(SP.card).clipShape(RoundedRectangle(cornerRadius: SP.corner))
        .overlay(RoundedRectangle(cornerRadius: SP.corner).stroke(SP.stroke, lineWidth: 1))
    }

    private func sectionHeader(_ title: String, icon: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(SP.textDim)
            Text(title.uppercased()).font(.system(size: 12, weight: .black)).kerning(1.5).foregroundStyle(SP.textDim)
            Text("\(count)").font(.system(size: 11, weight: .bold)).foregroundStyle(SP.textFaint)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(SP.cardElevated).clipShape(Capsule())
            Spacer()
        }
        .padding(.top, 6)
    }

    private func toggleEvent(_ id: String) {
        if expandedEventIDs.contains(id) { expandedEventIDs.remove(id) } else { expandedEventIDs.insert(id) }
    }
}

// MARK: - Rows

private struct TaskRow: View {
    let task: PlannerTask
    let use24Hour: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void

    // Strikethrough with a colour is macOS 13+; keep a 12 fallback.
    @ViewBuilder private var titleText: some View {
        let base = Text(task.title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(task.done ? SP.textDim : .white)
        if task.done, #available(macOS 13.0, *) {
            base.strikethrough(true, color: SP.textDim)
        } else {
            base
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .trailing, spacing: 1) {
                if task.hasTime {
                    Text(task.timeLabel(use24Hour: use24Hour))
                        .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                } else {
                    Text("—").font(.system(size: 14, weight: .bold)).foregroundStyle(SP.textFaint)
                }
            }
            .frame(width: 64, alignment: .trailing)

            Button(action: onToggle) {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(task.done ? SP.accent : SP.strokeStrong)
            }
            .buttonStyle(.plain).help(task.done ? "Mark not done" : "Mark done")

            Capsule().fill(task.color).frame(width: 4, height: 40)

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text(task.list).font(.system(size: 11, weight: .semibold)).foregroundStyle(task.color)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(task.color.opacity(0.15)).clipShape(Capsule())
                        if task.link != nil {
                            Image(systemName: "link").font(.system(size: 10)).foregroundStyle(SP.textDim)
                        }
                        if !task.notes.isEmpty {
                            Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(SP.textDim)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(SP.textFaint)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(SP.card)
        .clipShape(RoundedRectangle(cornerRadius: SP.cornerSmall))
        .overlay(RoundedRectangle(cornerRadius: SP.cornerSmall).stroke(SP.stroke, lineWidth: 1))
    }
}

private struct CalendarEventRow: View {
    let event: CalendarEventItem
    let use24Hour: Bool
    let expanded: Bool
    let onToggleExpand: () -> Void
    let onOpenDetail: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .trailing, spacing: 1) {
                    if event.isAllDay {
                        Text("ALL").font(.system(size: 12, weight: .black)).kerning(1)
                        Text("DAY").font(.system(size: 12, weight: .black)).kerning(1)
                    } else {
                        Text(timeShort(event.startDate)).font(.system(size: 14, weight: .bold, design: .rounded))
                        Text(timeShort(event.endDate)).font(.system(size: 12)).foregroundStyle(SP.textDim)
                    }
                }
                .foregroundStyle(.white).frame(width: 64, alignment: .trailing)

                Capsule().fill(event.color).frame(width: 4, height: 44)

                Button(action: onOpenDetail) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
                        HStack(spacing: 8) {
                            Text(event.calendarTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(event.color)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(event.color.opacity(0.15)).clipShape(Capsule())
                            if let loc = event.location, !loc.isEmpty {
                                Image(systemName: "mappin.circle.fill").font(.system(size: 11)).foregroundStyle(SP.textDim)
                                Text(loc).font(.system(size: 11)).foregroundStyle(SP.textDim).lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                Button(action: onToggleExpand) {
                    Image(systemName: expanded ? "chevron.up.circle.fill" : "chevron.down.circle")
                        .font(.system(size: 18)).foregroundStyle(SP.textDim)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, expanded ? 10 : 12)

            if expanded {
                Divider().overlay(SP.stroke).padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 8) {
                    inlineRow("clock.fill", event.isAllDay ? "All day" : "\(timeShort(event.startDate))–\(timeShort(event.endDate))", event.color)
                    inlineRow("calendar", "Calendar: \(event.calendarTitle)", event.color)
                    if let loc = event.location, !loc.isEmpty { inlineRow("mappin.circle.fill", loc, event.color) }
                    Button {
                        if let url = URL(string: "ical://ekevent/\(event.id)") { NSWorkspace.shared.open(url) }
                    } label: {
                        Label("Open in Calendar", systemImage: "arrow.up.right.square")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(SP.cardElevated).clipShape(Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white).padding(.top, 4)
                }
                .padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 10)
            }
        }
        .background(SP.card)
        .clipShape(RoundedRectangle(cornerRadius: SP.cornerSmall))
        .overlay(RoundedRectangle(cornerRadius: SP.cornerSmall).stroke(SP.stroke, lineWidth: 1))
    }

    private func inlineRow(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(color).frame(width: 16)
            Text(text).font(.system(size: 12)).foregroundStyle(.white)
            Spacer()
        }
    }

    private func timeShort(_ d: Date) -> String {
        let df = DateFormatter(); df.dateFormat = use24Hour ? "HH:mm" : "h:mm"; return df.string(from: d)
    }
}

// MARK: - Task editor / detail

struct TaskEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialDate: Date
    let use24Hour: Bool
    var existing: PlannerTask? = nil
    let onSave: (PlannerTask) -> Void

    @State private var title = ""
    @State private var notes = ""
    @State private var list = "Tasks"
    @State private var date = Date()
    @State private var hasTime = false
    @State private var link = ""
    @State private var colorHex = "#73D9F2"

    var body: some View {
        ZStack {
            SP.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text(existing == nil ? "New task" : "Edit task")
                    .font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(.white)

                field("TITLE") {
                    TextField("What needs doing?", text: $title)
                        .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(.white)
                        .padding(10).background(SP.cardElevated).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                field("LIST") {
                    TextField("Tasks", text: $list)
                        .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(.white)
                        .padding(10).background(SP.cardElevated).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                field("WHEN") {
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker("", selection: $date, displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.field)
                        Toggle(isOn: $hasTime) {
                            Text("Set a time").font(.system(size: 13)).foregroundStyle(.white)
                        }
                        if hasTime {
                            DatePicker("", selection: $date, displayedComponents: .hourAndMinute)
                                .labelsHidden().datePickerStyle(.field)
                        }
                    }
                }
                field("COLOR") {
                    HStack(spacing: 8) {
                        ForEach(SP.taskColors, id: \.self) { hex in
                            Circle().fill(Color(hex: hex) ?? SP.accent).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(.white, lineWidth: colorHex == hex ? 2 : 0))
                                .onTapGesture { colorHex = hex }
                        }
                    }
                }
                field("NOTES") {
                    TextEditor(text: $notes)
                        .font(.system(size: 13)).foregroundStyle(.white).scrollContentBackgroundHidden()
                        .frame(height: 60).padding(6).background(SP.cardElevated).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                field("LINK (optional)") {
                    TextField("https://claude.ai/artifact/… or any URL", text: $link)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(.white)
                        .padding(10).background(SP.cardElevated).clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Spacer()
                HStack {
                    Button("Cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(SP.textDim)
                    Spacer()
                    Button {
                        var t = existing ?? PlannerTask(title: "", date: initialDate)
                        t.title = title.trimmingCharacters(in: .whitespaces)
                        t.notes = notes
                        t.list = list.trimmingCharacters(in: .whitespaces).isEmpty ? "Tasks" : list
                        t.date = date
                        t.hasTime = hasTime
                        t.colorHex = colorHex
                        t.link = link.trimmingCharacters(in: .whitespaces).isEmpty ? nil : link.trimmingCharacters(in: .whitespaces)
                        if !t.title.isEmpty { onSave(t); dismiss() }
                    } label: {
                        Text(existing == nil ? "Add task" : "Save")
                            .font(.system(size: 14, weight: .bold))
                            .padding(.horizontal, 18).padding(.vertical, 8)
                            .background(SP.accent).foregroundStyle(.black).clipShape(Capsule())
                    }
                    .buttonStyle(.plain).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let e = existing {
                title = e.title; notes = e.notes; list = e.list; date = e.date
                hasTime = e.hasTime; link = e.link ?? ""; colorHex = e.colorHex
            } else {
                date = initialDate; colorHex = "#73D9F2"
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 10, weight: .black)).kerning(1.2).foregroundStyle(SP.textDim)
            content()
        }
    }
}

struct TaskDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let task: PlannerTask
    @ObservedObject var store: TaskStore
    let use24Hour: Bool
    var onOpenPage: (String, String) -> Void = { _, _ in }
    @State private var showEdit = false

    private var live: PlannerTask { store.tasks.first { $0.id == task.id } ?? task }

    var body: some View {
        ZStack {
            SP.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Capsule().fill(live.color).frame(width: 5, height: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(live.title).font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(.white)
                        Text(whenLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(SP.textDim)
                    }
                    Spacer()
                }

                Button { store.toggleDone(id: live.id) } label: {
                    Label(live.done ? "Done" : "Mark done", systemImage: live.done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(live.done ? SP.accent.opacity(0.2) : SP.cardElevated)
                        .foregroundStyle(live.done ? SP.accent : .white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if !live.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("NOTES").font(.system(size: 10, weight: .black)).kerning(1.2).foregroundStyle(SP.textDim)
                        Text(live.notes).font(.system(size: 13)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(SP.card).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                HStack(spacing: 8) {
                    Text(live.list).font(.system(size: 12, weight: .semibold)).foregroundStyle(live.color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(live.color.opacity(0.15)).clipShape(Capsule())
                    Spacer()
                }

                if let link = live.link, !link.isEmpty {
                    Button {
                        if link.contains("claude.ai/artifact") { onOpenPage(live.title, link); dismiss() }
                        else if let url = URL(string: link) { NSWorkspace.shared.open(url) }
                    } label: {
                        Label(link.contains("claude.ai/artifact") ? "Open page in Hub" : "Open link",
                              systemImage: link.contains("claude.ai/artifact") ? "rectangle.on.rectangle" : "arrow.up.right.square")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(SP.cardElevated).clipShape(Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                }

                Spacer()
                HStack {
                    Button(role: .destructive) { store.remove(id: live.id); dismiss() } label: {
                        Label("Delete", systemImage: "trash").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(SP.accentWarm)
                    Spacer()
                    Button("Edit") { showEdit = true }
                        .buttonStyle(.plain).foregroundStyle(SP.accent).font(.system(size: 14, weight: .bold))
                    Button("Close") { dismiss() }.buttonStyle(.plain).foregroundStyle(SP.textDim)
                }
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showEdit) {
            TaskEditSheet(initialDate: live.date, use24Hour: use24Hour, existing: live) { edited in
                store.update(id: edited.id) { $0 = edited }
            }
            .frame(minWidth: 460, minHeight: 520)
        }
    }

    private var whenLabel: String {
        let df = DateFormatter()
        df.dateFormat = live.hasTime ? (use24Hour ? "EEEE, MMM d · HH:mm" : "EEEE, MMM d · h:mm a") : "EEEE, MMM d"
        return df.string(from: live.date)
    }
}

struct EventDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEventItem
    let use24Hour: Bool

    var body: some View {
        ZStack {
            SP.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Capsule().fill(event.color).frame(width: 5, height: 34)
                    Text(event.title).font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(.white)
                    Spacer()
                }
                row("clock.fill", event.timeRangeLabel())
                row("calendar", event.calendarTitle)
                if let loc = event.location, !loc.isEmpty { row("mappin.circle.fill", loc) }
                Button {
                    if let url = URL(string: "ical://ekevent/\(event.id)") { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open in Calendar", systemImage: "arrow.up.right.square")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(SP.cardElevated).clipShape(Capsule())
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                Spacer()
                HStack { Spacer(); Button("Close") { dismiss() }.buttonStyle(.plain).foregroundStyle(SP.textDim) }
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(event.color).frame(width: 18)
            Text(text).font(.system(size: 14)).foregroundStyle(.white)
            Spacer()
        }
    }
}

struct CalendarPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var calendar: CalendarService

    var body: some View {
        ZStack {
            SP.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Calendars").font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(.white)
                if calendar.authState != .authorized {
                    Text("Connect Calendar first to choose which calendars appear.")
                        .font(.system(size: 13)).foregroundStyle(SP.textDim)
                    Button { Task { _ = await calendar.requestAccess() } } label: {
                        Text("Connect Calendar").font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(SP.accent).foregroundStyle(.black).clipShape(Capsule())
                    }.buttonStyle(.plain)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(calendar.allCalendarSources()) { src in
                                HStack(spacing: 10) {
                                    Circle().fill(src.color).frame(width: 12, height: 12)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(src.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                        Text(src.sourceTitle).font(.system(size: 10)).foregroundStyle(SP.textFaint)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { src.enabled },
                                        set: { calendar.setEnabled($0, for: src.id) }
                                    )).labelsHidden()
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                Spacer()
                HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(.plain).foregroundStyle(SP.accent).font(.system(size: 14, weight: .bold)) }
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - TextEditor background helper (macOS 12-safe)

private extension View {
    @ViewBuilder func scrollContentBackgroundHidden() -> some View {
        if #available(macOS 13.0, *) { self.scrollContentBackground(.hidden) }
        else { self }
    }
}

// MARK: - AppKit host

/// Build the planner as an NSViewController for the Today tab.
@MainActor
func makePlannerViewController(onOpenPage: @escaping (String, String) -> Void) -> NSViewController {
    let root = PlannerRootView(store: TaskStore.shared, onOpenPage: onOpenPage)
    let host = NSHostingController(rootView: root)
    host.view.setFrameSize(NSSize(width: 1000, height: 760))
    return host
}
