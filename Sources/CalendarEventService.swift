import Foundation
import EventKit
import SwiftUI
import Combine

struct CalendarEventItem: Identifiable, Hashable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarID: String
    let calendarTitle: String
    let colorHex: UInt32
    let appLink: String?
    let organizer: String?
    let isLark: Bool

    init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        calendarID: String,
        calendarTitle: String,
        colorHex: UInt32,
        appLink: String? = nil,
        organizer: String? = nil,
        isLark: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.calendarTitle = calendarTitle
        self.colorHex = colorHex
        self.appLink = appLink
        self.organizer = organizer
        self.isLark = isLark
    }

    private static let hhmmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var color: Color { Color(hex: colorHex) }

    var timeLabel: String {
        if isAllDay { return "全天" }
        return Self.hhmmFormatter.string(from: startDate)
    }

    var timeRangeLabel: String {
        if isAllDay { return "全天" }
        let startStr = Self.hhmmFormatter.string(from: startDate)
        let endStr = Self.hhmmFormatter.string(from: endDate)
        if endDate > startDate && endStr != startStr {
            return "\(startStr)-\(endStr)"
        }
        return startStr
    }
}

final class CalendarEventService: ObservableObject {
    static let shared = CalendarEventService()

    private let store = EKEventStore()
    private let gregorian: Calendar
    private let keyFormatter: DateFormatter
    private var lastLoadedYear: Int
    private var lastLoadedMonth: Int

    @Published var authorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var availableCalendars: [EKCalendar] = []
    @Published var eventsByDayKey: [String: [CalendarEventItem]] = [:]

    var isAuthorized: Bool {
        authorizationStatus == .fullAccess
    }

    private init() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        self.gregorian = cal

        let df = DateFormatter()
        df.calendar = cal
        df.dateFormat = "yyyy-MM-dd"
        self.keyFormatter = df

        let now = Date()
        self.lastLoadedYear = cal.component(.year, from: now)
        self.lastLoadedMonth = cal.component(.month, from: now)

        refreshAuthorizationStatus()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: .EKEventStoreChanged,
            object: store
        )
    }

    func refreshAuthorizationStatus() {
        let status = EKEventStore.authorizationStatus(for: .event)
        DispatchQueue.main.async {
            self.authorizationStatus = status
            if self.isAuthorized {
                self.reloadCalendarsAndEvents()
            }
        }
    }

    func requestAccessIfNeeded(completion: ((Bool) -> Void)? = nil) {
        let current = EKEventStore.authorizationStatus(for: .event)
        if current == .fullAccess {
            DispatchQueue.main.async {
                self.authorizationStatus = current
                self.reloadCalendarsAndEvents()
                completion?(true)
            }
            return
        }

        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.authorizationStatus = EKEventStore.authorizationStatus(for: .event)
                if granted {
                    self.reloadCalendarsAndEvents()
                }
                completion?(granted)
            }
        }
    }

    @objc private func handleStoreChanged() {
        DispatchQueue.main.async {
            self.reloadCalendarsAndEvents()
        }
    }

    func reloadCalendarsAndEvents() {
        guard isAuthorized else { return }
        let cals = store.calendars(for: .event)
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        self.availableCalendars = cals

        // Auto-hide built-in Holiday subscription calendars on first setup to avoid duplicate holiday dots
        if !UserDefaults.standard.bool(forKey: "didAutoFilterHolidayCalendars") {
            let holidayCals = cals.filter {
                $0.type == .subscription && ($0.title.contains("节假日") || $0.title.lowercased().contains("holiday"))
            }
            if !holidayCals.isEmpty {
                var hidden = Set(AppSettings.shared.hiddenCalendarIDs)
                for hc in holidayCals { hidden.insert(hc.calendarIdentifier) }
                AppSettings.shared.hiddenCalendarIDs = Array(hidden)
            }
            UserDefaults.standard.set(true, forKey: "didAutoFilterHolidayCalendars")
        }

        loadEvents(year: lastLoadedYear, month: lastLoadedMonth)
    }

    func loadEvents(year: Int, month: Int) {
        lastLoadedYear = year
        lastLoadedMonth = month
        guard isAuthorized else { return }

        var comp = DateComponents()
        comp.year = year
        comp.month = month
        comp.day = 1
        guard let monthStart = gregorian.date(from: comp),
              let rangeStart = gregorian.date(byAdding: .day, value: -7, to: monthStart),
              let rangeEnd = gregorian.date(byAdding: .day, value: 45, to: monthStart) else {
            return
        }

        let hiddenIDs = Set(AppSettings.shared.hiddenCalendarIDs)
        let selectedCals = store.calendars(for: .event).filter { !hiddenIDs.contains($0.calendarIdentifier) }
        guard !selectedCals.isEmpty else {
            self.eventsByDayKey = [:]
            return
        }

        let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: selectedCals)
        let ekEvents = store.events(matching: predicate)

        var grouped: [String: [CalendarEventItem]] = [:]
        for ev in ekEvents {
            guard let startDate = ev.startDate, let endDate = ev.endDate else { continue }
            let colorHex = Self.cgColorToHex(ev.calendar.cgColor)
            let item = CalendarEventItem(
                id: "\(ev.eventIdentifier ?? UUID().uuidString)_\(Int(startDate.timeIntervalSince1970))",
                title: ev.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? ev.title! : "(无标题日程)",
                startDate: startDate,
                endDate: endDate,
                isAllDay: ev.isAllDay,
                calendarID: ev.calendar.calendarIdentifier,
                calendarTitle: ev.calendar.title,
                colorHex: colorHex
            )

            // Expand multi-day events across each covered day within visible range
            let dayStart = max(gregorian.startOfDay(for: startDate), rangeStart)
            let effectiveEnd: Date
            if ev.isAllDay {
                effectiveEnd = min(gregorian.startOfDay(for: endDate), rangeEnd)
            } else {
                let adjustedEnd = endDate.timeIntervalSince(startDate) > 0
                    ? endDate.addingTimeInterval(-1)
                    : startDate
                effectiveEnd = min(gregorian.startOfDay(for: adjustedEnd), rangeEnd)
            }

            var cursor = dayStart
            var safety = 0
            while cursor <= effectiveEnd && safety < 60 {
                let key = keyFormatter.string(from: cursor)
                grouped[key, default: []].append(item)
                guard let next = gregorian.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
                safety += 1
            }
        }

        // Sort each day's events: all-day first, then chronological
        for key in grouped.keys {
            grouped[key]?.sort { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                return a.startDate < b.startDate
            }
        }
        self.eventsByDayKey = grouped
    }

    func events(forDayKey key: String) -> [CalendarEventItem] {
        eventsByDayKey[key] ?? []
    }

    func writableCalendars() -> [EKCalendar] {
        availableCalendars.filter { $0.allowsContentModifications }
    }

    func preferredDefaultCalendarID() -> String? {
        let writable = writableCalendars()
        let saved = AppSettings.shared.defaultEventCalendarID
        if !saved.isEmpty, writable.contains(where: { $0.calendarIdentifier == saved }) {
            return saved
        }
        // Prefer QQ / Exchange / CalDAV calendars automatically if present
        if let qq = writable.first(where: {
            let src = $0.source.title.lowercased()
            let title = $0.title.lowercased()
            return src.contains("qq") || src.contains("dav") || title.contains("qq")
        }) {
            return qq.calendarIdentifier
        }
        return store.defaultCalendarForNewEvents?.calendarIdentifier ?? writable.first?.calendarIdentifier
    }

    @discardableResult
    func createEvent(title: String, on date: Date, isAllDay: Bool, hour: Int, minute: Int, calendarID: String?) -> Bool {
        guard isAuthorized else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let event = EKEvent(eventStore: store)
        event.title = trimmed
        event.isAllDay = isAllDay

        var comps = gregorian.dateComponents([.year, .month, .day], from: date)
        if isAllDay {
            comps.hour = 0
            comps.minute = 0
            let start = gregorian.date(from: comps) ?? date
            event.startDate = start
            event.endDate = start
        } else {
            comps.hour = hour
            comps.minute = minute
            let start = gregorian.date(from: comps) ?? date
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
        }

        if let cid = calendarID, let cal = store.calendar(withIdentifier: cid), cal.allowsContentModifications {
            event.calendar = cal
            AppSettings.shared.defaultEventCalendarID = cid
        } else if let def = store.defaultCalendarForNewEvents {
            event.calendar = def
        } else if let first = writableCalendars().first {
            event.calendar = first
        } else {
            return false
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
            reloadCalendarsAndEvents()
            return true
        } catch {
            return false
        }
    }

    private static func cgColorToHex(_ cgColor: CGColor?) -> UInt32 {
        guard let cg = cgColor,
              let rgb = cg.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
              let c = rgb.components, c.count >= 3 else {
            return 0x2474E5
        }
        let r = UInt32(max(0, min(255, Int((c[0] * 255).rounded()))))
        let g = UInt32(max(0, min(255, Int((c[1] * 255).rounded()))))
        let b = UInt32(max(0, min(255, Int((c[2] * 255).rounded()))))
        return (r << 16) | (g << 8) | b
    }
}
