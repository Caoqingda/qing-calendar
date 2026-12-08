import Foundation
import Combine

private struct HolidayCNResponse: Decodable {
    let year: Int
    let days: [HolidayCNDay]
}

private struct HolidayCNDay: Decodable {
    let name: String
    let date: String
    let isOffDay: Bool
}

struct CachedHolidayYear: Codable {
    let year: Int
    let restDays: [String]
    let workDays: [String]
    let dayNames: [String: String]?
    let updatedAt: Date
}

struct HolidayPeriodSummary: Identifiable {
    let id: String
    let name: String
    let startDate: Date
    let endDate: Date
    let restDayCount: Int
    let adjustedWorkdays: [String] // e.g. ["02/14", "02/28"]
    let daysFromToday: Int
}

final class HolidaySyncService: ObservableObject {
    static let shared = HolidaySyncService()

    @Published private(set) var syncedYears: [Int] = []
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var isSyncing = false
    @Published private(set) var statusText = "使用本地内置数据"

    private let cacheKey = "cachedHolidayYearsV2"
    private let refreshInterval: TimeInterval = 7 * 24 * 3600 // 7 days
    private let lock = NSLock()
    private var yearMap: [Int: (rest: Set<String>, work: Set<String>, names: [String: String], updatedAt: Date)] = [:]
    private var inFlightYears = Set<Int>()
    private var periodicTimer: Timer?

    private init() {
        loadFromCache()
        startAutoSync()
    }

    /// Returns cached remote badge for a date if that year has been synced online; nil means fall back to built-in table.
    func remoteBadge(year: Int, dateKey: String) -> DayBadgeType? {
        lock.withLock {
            guard let entry = yearMap[year] else { return nil }
            if entry.rest.contains(dateKey) { return DayBadgeType.rest }
            if entry.work.contains(dateKey) { return DayBadgeType.work }
            return DayBadgeType.none
        }
    }

    /// Returns cached holiday name map (dateKey -> official holiday name) for a year if synced.
    func remoteYearData(year: Int) -> (rest: Set<String>, work: Set<String>, names: [String: String])? {
        lock.withLock {
            guard let entry = yearMap[year] else { return nil }
            return (entry.rest, entry.work, entry.names)
        }
    }

    func startAutoSync() {
        periodicTimer?.invalidate()
        // Check once a day in background
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            self?.syncDefaultYears(force: false)
        }
        syncDefaultYears(force: false)
    }

    func syncDefaultYears(force: Bool = false) {
        let curYear = Calendar(identifier: .gregorian).component(.year, from: Date())
        syncYears([curYear - 1, curYear, curYear + 1], force: force)
    }

    /// Dynamically syncs a year when the user browses to it (e.g. 2028 once announced).
    func ensureYearSynced(_ year: Int) {
        guard year >= 2020 && year <= 2050 else { return }
        syncYears([year], force: false)
    }

    func syncYears(_ years: [Int], force: Bool) {
        let now = Date()
        let toFetch: [Int] = years.filter { y in
            lock.lock()
            defer { lock.unlock() }
            if inFlightYears.contains(y) { return false }
            if !force, let existing = yearMap[y], now.timeIntervalSince(existing.updatedAt) < refreshInterval {
                return false
            }
            inFlightYears.insert(y)
            return true
        }
        guard !toFetch.isEmpty else { return }

        DispatchQueue.main.async {
            self.isSyncing = true
            self.statusText = "正在同步国务院法定节假日..."
        }

        Task {
            var anySuccess = false
            for y in toFetch {
                if let resp = await fetchYear(y) {
                    var rest = Set<String>()
                    var work = Set<String>()
                    var names: [String: String] = [:]
                    for d in resp.days {
                        names[d.date] = d.name
                        if d.isOffDay {
                            rest.insert(d.date)
                        } else {
                            work.insert(d.date)
                        }
                    }
                    self.recordSyncedYear(resp.year, rest: rest, work: work, names: names, requestedYear: y)
                    anySuccess = true
                } else {
                    self.clearInFlight(y)
                }
            }

            if anySuccess {
                saveToCache()
            }

            let didSync = anySuccess
            await MainActor.run {
                self.isSyncing = false
                self.publishSummary(hadNewSuccess: didSync)
            }
        }
    }

    private func recordSyncedYear(_ year: Int, rest: Set<String>, work: Set<String>, names: [String: String], requestedYear: Int) {
        lock.withLock {
            yearMap[year] = (rest, work, names, Date())
            inFlightYears.remove(requestedYear)
        }
    }

    private func clearInFlight(_ year: Int) {
        _ = lock.withLock {
            inFlightYears.remove(year)
        }
    }

    private func fetchYear(_ year: Int) async -> HolidayCNResponse? {
        let urls = [
            "https://fastly.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json",
            "https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/\(year).json"
        ]
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)

        for raw in urls {
            guard let url = URL(string: raw) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                let decoded = try JSONDecoder().decode(HolidayCNResponse.self, from: data)
                if !decoded.days.isEmpty {
                    return decoded
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func loadFromCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let items = try? JSONDecoder().decode([CachedHolidayYear].self, from: data) else {
            return
        }
        lock.withLock {
            for item in items {
                yearMap[item.year] = (Set(item.restDays), Set(item.workDays), item.dayNames ?? [:], item.updatedAt)
            }
        }
        publishSummary(hadNewSuccess: false)
    }

    private func saveToCache() {
        let items: [CachedHolidayYear] = lock.withLock {
            yearMap.map { (year, val) in
                CachedHolidayYear(
                    year: year,
                    restDays: Array(val.rest).sorted(),
                    workDays: Array(val.work).sorted(),
                    dayNames: val.names,
                    updatedAt: val.updatedAt
                )
            }.sorted { $0.year < $1.year }
        }

        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private func publishSummary(hadNewSuccess: Bool) {
        lock.lock()
        let years = yearMap.keys.sorted()
        let latest = yearMap.values.map { $0.updatedAt }.max()
        lock.unlock()

        self.syncedYears = years
        self.lastSyncDate = latest
        if years.isEmpty {
            self.statusText = "使用本地内置兜底数据（2024–2027）"
        } else {
            let yearStr = years.map(String.init).joined(separator: "、")
            self.statusText = "已同步国务院放假数据：\(yearStr) 年"
        }
        if hadNewSuccess {
            ChineseCalendarEngine.shared.invalidateCache()
            self.objectWillChange.send()
        }
    }
}
