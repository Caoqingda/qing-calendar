import Foundation
import Combine

/// Read-only Feishu / Lark calendar sync backed by the user's local `lark-cli` installation.
/// No credentials are stored in QingCalendar; authentication relies entirely on `lark-cli` (user identity).
final class LarkCalendarService: ObservableObject {
    static let shared = LarkCalendarService()

    @Published var eventsByDayKey: [String: [CalendarEventItem]] = [:]
    @Published var isSyncing: Bool = false
    @Published var lastError: String? = nil
    @Published var lastSyncedAt: Date? = nil
    @Published var cliPath: String? = nil

    private let queue = DispatchQueue(label: "com.qingda.qingcalendar.lark", qos: .userInitiated)
    private let gregorian: Calendar
    private let keyFormatter: DateFormatter
    private let isoOffsetFormatter: ISO8601DateFormatter
    private let isoFractionalFormatter: ISO8601DateFormatter
    private let cacheKey = "cachedLarkEventsV1"

    private var monthEvents: [String: [CalendarEventItem]] = [:] // "yyyy-MM" -> events
    private var monthSyncedAt: [String: Date] = [:]
    private var inFlightMonths = Set<String>()
    private var lastRequestedYear: Int
    private var lastRequestedMonth: Int
    private var periodicTimer: Timer?

    private struct CachedEvent: Codable {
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
    }

    private struct CachedStore: Codable {
        let updatedAt: Date
        let months: [String: [CachedEvent]]
    }

    private struct AgendaEnvelope: Decodable {
        let ok: Bool?
        let data: [AgendaEvent]?
        let error: AgendaError?
    }

    private struct AgendaError: Decodable {
        let message: String?
    }

    private struct AgendaEvent: Decodable {
        let event_id: String?
        let summary: String?
        let status: String?
        let self_rsvp_status: String?
        let color: Int32?
        let app_link: String?
        let start_time: AgendaTime?
        let end_time: AgendaTime?
        let event_organizer: AgendaOrganizer?
    }

    private struct AgendaTime: Decodable {
        let datetime: String?
        let date: String?
        let timestamp: String?
    }

    private struct AgendaOrganizer: Decodable {
        let display_name: String?
    }

    var isAvailable: Bool {
        cliPath != nil
    }

    private init() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        self.gregorian = cal

        let df = DateFormatter()
        df.calendar = cal
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        self.keyFormatter = df

        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        iso.formatOptions = [.withInternetDateTime]
        self.isoOffsetFormatter = iso

        let isoFrac = ISO8601DateFormatter()
        isoFrac.timeZone = .current
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFractionalFormatter = isoFrac

        let now = Date()
        self.lastRequestedYear = cal.component(.year, from: now)
        self.lastRequestedMonth = cal.component(.month, from: now)

        self.cliPath = Self.detectCliPath()
        loadCache()
        startPeriodicRefresh()
    }

    deinit {
        periodicTimer?.invalidate()
    }

    private func startPeriodicRefresh() {
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            guard let self, AppSettings.shared.showLarkEvents else { return }
            self.loadEvents(year: self.lastRequestedYear, month: self.lastRequestedMonth, force: true)
        }
        if let timer = periodicTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func events(forDayKey key: String) -> [CalendarEventItem] {
        eventsByDayKey[key] ?? []
    }

    func refreshIfStale() {
        guard AppSettings.shared.showLarkEvents else { return }
        loadEvents(year: lastRequestedYear, month: lastRequestedMonth, force: false)
    }

    func forceRefresh() {
        if cliPath == nil {
            cliPath = Self.detectCliPath()
        }
        loadEvents(year: lastRequestedYear, month: lastRequestedMonth, force: true)
    }

    func loadEvents(year: Int, month: Int, force: Bool = false) {
        lastRequestedYear = year
        lastRequestedMonth = month
        guard AppSettings.shared.showLarkEvents else { return }

        let monthKey = String(format: "%04d-%02d", year, month)
        if !force, let synced = monthSyncedAt[monthKey], Date().timeIntervalSince(synced) < 180 {
            return
        }

        let resolvedCli = cliPath ?? Self.detectCliPath()
        if resolvedCli != cliPath {
            DispatchQueue.main.async { self.cliPath = resolvedCli }
        }
        guard let executablePath = resolvedCli else {
            DispatchQueue.main.async {
                self.lastError = "未检测到本机 lark-cli"
            }
            return
        }

        queue.async { [weak self] in
            guard let self else { return }
            if self.inFlightMonths.contains(monthKey) { return }
            self.inFlightMonths.insert(monthKey)

            DispatchQueue.main.async {
                self.isSyncing = true
            }

            defer {
                self.inFlightMonths.remove(monthKey)
                DispatchQueue.main.async {
                    self.isSyncing = !self.inFlightMonths.isEmpty
                }
            }

            var comp = DateComponents()
            comp.year = year
            comp.month = month
            comp.day = 1
            guard let monthStart = self.gregorian.date(from: comp),
                  let rangeStart = self.gregorian.date(byAdding: .day, value: -7, to: monthStart),
                  let rangeEnd = self.gregorian.date(byAdding: .day, value: 45, to: monthStart) else {
                return
            }

            let startStr = self.isoOffsetFormatter.string(from: rangeStart)
            let endStr = self.isoOffsetFormatter.string(from: rangeEnd)

            let result = self.runLarkCli(
                executablePath: executablePath,
                arguments: ["calendar", "+agenda", "--start", startStr, "--end", endStr, "--as", "user", "--format", "json"]
            )

            switch result {
            case .failure(let message):
                DispatchQueue.main.async {
                    self.lastError = message
                }
            case .success(let rawItems):
                let parsed = self.convertEvents(rawItems)
                DispatchQueue.main.async {
                    self.monthEvents[monthKey] = parsed
                    self.monthSyncedAt[monthKey] = Date()
                    self.lastSyncedAt = Date()
                    self.lastError = nil
                    self.rebuildGroupedEvents()
                    self.saveCache()
                }
            }
        }
    }

    // MARK: - CLI Execution

    private enum CliResult {
        case success([AgendaEvent])
        case failure(String)
    }

    private func runLarkCli(executablePath: String, arguments: [String]) -> CliResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let binDir = URL(fileURLWithPath: executablePath).deletingLastPathComponent().path
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(binDir):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return .failure("无法启动 lark-cli: \(error.localizedDescription)")
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        if let envelope = try? JSONDecoder().decode(AgendaEnvelope.self, from: outData) {
            if envelope.ok == false {
                let msg = envelope.error?.message ?? "lark-cli 返回错误，请检查登录状态"
                return .failure(msg)
            }
            if let data = envelope.data {
                return .success(data)
            }
        }

        if proc.terminationStatus != 0 {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = errText.isEmpty ? "lark-cli 执行失败 (code \(proc.terminationStatus))" : errText
            return .failure(String(fallback.prefix(120)))
        }

        return .failure("解析飞书日程响应失败")
    }

    // MARK: - Event Parsing & Grouping

    private func convertEvents(_ raw: [AgendaEvent]) -> [CalendarEventItem] {
        var items: [CalendarEventItem] = []
        items.reserveCapacity(raw.count)

        for ev in raw {
            if ev.status?.lowercased() == "cancelled" { continue }
            if ev.self_rsvp_status?.lowercased() == "decline" { continue }

            guard let start = parseTime(ev.start_time) else { continue }
            let end = parseTime(ev.end_time) ?? (start.date.addingTimeInterval(start.isAllDay ? 0 : 3600), start.isAllDay)

            let rawTitle = ev.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = rawTitle.isEmpty ? "(无标题日程)" : rawTitle
            let colorHex = Self.larkColorToHex(ev.color)
            let baseID = ev.event_id ?? UUID().uuidString

            items.append(CalendarEventItem(
                id: "lark_\(baseID)_\(Int(start.date.timeIntervalSince1970))",
                title: title,
                startDate: start.date,
                endDate: end.date,
                isAllDay: start.isAllDay,
                calendarID: "lark_primary",
                calendarTitle: "飞书日历",
                colorHex: colorHex,
                appLink: ev.app_link,
                organizer: ev.event_organizer?.display_name,
                isLark: true
            ))
        }
        return items
    }

    private func parseTime(_ time: AgendaTime?) -> (date: Date, isAllDay: Bool)? {
        guard let time else { return nil }
        if let dt = time.datetime, !dt.isEmpty {
            if let d = isoOffsetFormatter.date(from: dt) ?? isoFractionalFormatter.date(from: dt) {
                return (d, false)
            }
        }
        if let dateStr = time.date, !dateStr.isEmpty {
            if let d = keyFormatter.date(from: dateStr) {
                return (d, true)
            }
        }
        if let ts = time.timestamp, let sec = Double(ts) {
            return (Date(timeIntervalSince1970: sec), false)
        }
        return nil
    }

    private func rebuildGroupedEvents() {
        // Deduplicate events across overlapping month fetch windows by event id
        var uniqueByID: [String: CalendarEventItem] = [:]
        for list in monthEvents.values {
            for item in list {
                uniqueByID[item.id] = item
            }
        }

        var grouped: [String: [CalendarEventItem]] = [:]
        for item in uniqueByID.values {
            let dayStart = gregorian.startOfDay(for: item.startDate)
            let effectiveEnd: Date
            if item.isAllDay {
                let endDay = gregorian.startOfDay(for: item.endDate)
                if endDay > dayStart, let prev = gregorian.date(byAdding: .day, value: -1, to: endDay) {
                    effectiveEnd = prev
                } else {
                    effectiveEnd = dayStart
                }
            } else {
                let adjustedEnd = item.endDate.timeIntervalSince(item.startDate) > 0
                    ? item.endDate.addingTimeInterval(-1)
                    : item.startDate
                effectiveEnd = gregorian.startOfDay(for: adjustedEnd)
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

        for key in grouped.keys {
            grouped[key]?.sort { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.startDate != b.startDate { return a.startDate < b.startDate }
                return a.title < b.title
            }
        }
        self.eventsByDayKey = grouped
    }

    private static func larkColorToHex(_ color: Int32?) -> UInt32 {
        guard let c = color, c != -1, c != 0 else {
            return 0x3370FF // Feishu / Lark brand blue
        }
        let rgb = UInt32(bitPattern: c) & 0x00FFFFFF
        return rgb == 0 ? 0x3370FF : rgb
    }

    // MARK: - Local Cache

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let store = try? JSONDecoder().decode(CachedStore.self, from: data) else {
            return
        }
        var restored: [String: [CalendarEventItem]] = [:]
        for (k, list) in store.months {
            restored[k] = list.map {
                CalendarEventItem(
                    id: $0.id,
                    title: $0.title,
                    startDate: $0.startDate,
                    endDate: $0.endDate,
                    isAllDay: $0.isAllDay,
                    calendarID: $0.calendarID,
                    calendarTitle: $0.calendarTitle,
                    colorHex: $0.colorHex,
                    appLink: $0.appLink,
                    organizer: $0.organizer,
                    isLark: true
                )
            }
        }
        self.monthEvents = restored
        self.lastSyncedAt = store.updatedAt
        rebuildGroupedEvents()
    }

    private func saveCache() {
        // Keep only the 6 most recent month keys in cache
        let recentKeys = monthEvents.keys.sorted(by: >).prefix(6)
        var pruned: [String: [CachedEvent]] = [:]
        for k in recentKeys {
            pruned[k] = (monthEvents[k] ?? []).map {
                CachedEvent(
                    id: $0.id,
                    title: $0.title,
                    startDate: $0.startDate,
                    endDate: $0.endDate,
                    isAllDay: $0.isAllDay,
                    calendarID: $0.calendarID,
                    calendarTitle: $0.calendarTitle,
                    colorHex: $0.colorHex,
                    appLink: $0.appLink,
                    organizer: $0.organizer
                )
            }
        }
        let store = CachedStore(updatedAt: Date(), months: pruned)
        if let data = try? JSONEncoder().encode(store) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    // MARK: - Auto-Detect lark-cli Binary

    static func detectCliPath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        var candidates: [String] = [
            "/opt/homebrew/bin/lark-cli",
            "/usr/local/bin/lark-cli",
            "\(home)/.local/bin/lark-cli",
            "\(home)/.volta/bin/lark-cli",
            "\(home)/.asdf/shims/lark-cli",
            "\(home)/.local/share/mise/shims/lark-cli"
        ]

        // Scan ~/.nvm/versions/node/*/bin/lark-cli (newest version first)
        let nvmDir = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmDir) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for ver in sorted {
                candidates.append("\(nvmDir)/\(ver)/bin/lark-cli")
            }
        }

        // Scan ~/.fnm/node-versions/*/installation/bin/lark-cli
        let fnmDir = "\(home)/.fnm/node-versions"
        if let versions = try? fm.contentsOfDirectory(atPath: fnmDir) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for ver in sorted {
                candidates.append("\(fnmDir)/\(ver)/installation/bin/lark-cli")
            }
        }

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }
}
