import Foundation
import EventKit
import SwiftUI
import Combine
import AppKit

// Artifact Hub — Sorted-3-style planner.
// EventKit calendar service, ported from the EM Boards study planner and
// trimmed to macOS only. Reads the user's iCal/Calendar events so every task
// and appointment for a day lands in one timeline.

// MARK: - Calendar event model (UI-friendly snapshot of EKEvent)

struct CalendarEventItem: Identifiable, Hashable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let calendarTitle: String
    /// EKCalendar.calendarIdentifier — stable, unlike the title.
    let calendarID: String
    let calendarColorHex: String

    var color: Color { Color(hex: calendarColorHex) ?? .blue }

    func timeLabel(use24Hour: Bool = false) -> String {
        if isAllDay { return "All day" }
        let df = DateFormatter()
        df.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return df.string(from: startDate)
    }

    func timeRangeLabel() -> String {
        if isAllDay { return "All day" }
        let df = DateFormatter()
        df.timeStyle = .short
        return "\(df.string(from: startDate))–\(df.string(from: endDate))"
    }
}

/// One row in the calendar-picker sheet.
struct CalendarSourceInfo: Identifiable, Hashable {
    var id: String
    var title: String
    var sourceTitle: String
    var colorHex: String
    var enabled: Bool

    var color: Color { Color(hex: colorHex) ?? .blue }
}

// MARK: - Calendar service

@MainActor
final class CalendarService: ObservableObject {
    enum AuthState: Equatable {
        case notDetermined, denied, restricted, writeOnly, authorized, unknown
    }

    @Published var authState: AuthState = .notDetermined
    @Published var events: [CalendarEventItem] = []
    @Published var lastSync: Date? = nil
    @Published var lastError: String? = nil

    /// Identifiers of EKCalendar instances the user has DISABLED in our picker.
    @Published var disabledCalendarIDs: Set<String> = []

    private let store = EKEventStore()
    private let disabledKey = "artifactHubDisabledCalendarIDs_v1"
    private var cancellables: Set<AnyCancellable> = []

    init() {
        if let arr = UserDefaults.standard.array(forKey: disabledKey) as? [String] {
            disabledCalendarIDs = Set(arr)
        }
        refreshAuthState()
        NotificationCenter.default
            .publisher(for: .EKEventStoreChanged, object: store)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.refetchCurrentRange() }
            }
            .store(in: &cancellables)
    }

    private func saveDisabled() {
        UserDefaults.standard.set(Array(disabledCalendarIDs), forKey: disabledKey)
    }

    // MARK: - Calendar picker

    func allCalendarSources() -> [CalendarSourceInfo] {
        guard authState == .authorized else { return [] }
        let cals = store.calendars(for: .event)
        return cals.map { c in
            let hex = hexString(fromCalendar: c)
            return CalendarSourceInfo(
                id: c.calendarIdentifier,
                title: c.title,
                sourceTitle: c.source?.title ?? "",
                colorHex: hex,
                enabled: !disabledCalendarIDs.contains(c.calendarIdentifier)
            )
        }
        .sorted { $0.sourceTitle == $1.sourceTitle ? $0.title < $1.title : $0.sourceTitle < $1.sourceTitle }
    }

    func setEnabled(_ enabled: Bool, for calendarID: String) {
        if enabled { disabledCalendarIDs.remove(calendarID) }
        else { disabledCalendarIDs.insert(calendarID) }
        saveDisabled()
        Task { await refetchCurrentRange() }
    }

    // MARK: - Authorization

    func refreshAuthState() {
        let status = EKEventStore.authorizationStatus(for: .event)
        // Reference the macOS 14+ enum cases (.fullAccess / .writeOnly) only
        // where they exist, so this compiles against a 12.0 deployment target.
        if #available(macOS 14.0, *) {
            switch status {
            case .notDetermined:    authState = .notDetermined
            case .denied:           authState = .denied
            case .restricted:       authState = .restricted
            case .writeOnly:        authState = .writeOnly
            case .fullAccess:       authState = .authorized
            default:                authState = .unknown
            }
        } else {
            switch status {
            case .notDetermined:    authState = .notDetermined
            case .denied:           authState = .denied
            case .restricted:       authState = .restricted
            case .authorized:       authState = .authorized
            default:                authState = .unknown
            }
        }
    }

    @discardableResult
    func requestAccess() async -> Bool {
        do {
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = try await store.requestFullAccessToEvents()
            } else {
                granted = try await store.requestAccess(to: .event)
            }
            refreshAuthState()
            if !granted {
                lastError = "Calendar access was not granted. Open System Settings → Privacy & Security → Calendars to enable."
            }
            return granted
        } catch {
            lastError = "Calendar access error: \(error.localizedDescription)"
            refreshAuthState()
            return false
        }
    }

    func openSystemSettings() {
        let str = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        if let url = URL(string: str) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Fetching

    private var lastRange: (Date, Date)?

    func fetchEvents(from start: Date, to end: Date) async {
        guard authState == .authorized else { return }
        lastRange = (start, end)
        let cal = Calendar.current
        let rangeStart = cal.startOfDay(for: start)
        let rangeEnd   = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: end)) ?? end
        let allCals = store.calendars(for: .event)
        let enabledCals = allCals.filter { !disabledCalendarIDs.contains($0.calendarIdentifier) }
        let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd,
                                                 calendars: enabledCals.isEmpty ? nil : enabledCals)
        let ekEvents = store.events(matching: predicate)
        let items = ekEvents.map { ev -> CalendarEventItem in
            let hex = hexString(fromCalendar: ev.calendar)
            return CalendarEventItem(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "(Untitled)",
                startDate: ev.startDate ?? rangeStart,
                endDate: ev.endDate ?? (ev.startDate ?? rangeStart),
                isAllDay: ev.isAllDay,
                location: ev.location,
                calendarTitle: ev.calendar.title,
                calendarID: ev.calendar.calendarIdentifier,
                calendarColorHex: hex
            )
        }
        self.events = items.sorted { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay && !rhs.isAllDay }
            return lhs.startDate < rhs.startDate
        }
        self.lastSync = Date()
    }

    private func refetchCurrentRange() async {
        if let (start, end) = lastRange {
            await fetchEvents(from: start, to: end)
        }
    }

    func events(on day: Date) -> [CalendarEventItem] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd   = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        return events.filter { ev in ev.endDate > dayStart && ev.startDate < dayEnd }
    }
}

// MARK: - Calendar colour → hex string helper

private func hexString(fromCalendar cal: EKCalendar) -> String {
    let cg: CGColor? = (cal.color as NSColor?)?.cgColor
    return hexString(from: cg) ?? "#3478F6"
}

private func hexString(from cgColor: CGColor?) -> String? {
    guard let cg = cgColor,
          let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let converted = cg.converted(to: srgb, intent: .defaultIntent, options: nil),
          let comps = converted.components, comps.count >= 3 else { return nil }
    let r = Int((comps[0] * 255).rounded())
    let g = Int((comps[1] * 255).rounded())
    let b = Int((comps[2] * 255).rounded())
    return String(format: "#%02X%02X%02X", r, g, b)
}

// MARK: - SwiftUI Color hex helpers (shared by the planner)

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt32(s, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255
        let g = Double((val >> 8)  & 0xFF) / 255
        let b = Double( val        & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    /// Hex string (no alpha) for persistence.
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        let r = Int((ns.redComponent   * 255).rounded())
        let g = Int((ns.greenComponent * 255).rounded())
        let b = Int((ns.blueComponent  * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
