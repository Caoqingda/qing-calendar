import Foundation

enum DayBadgeType {
    case none
    case rest   // 法定节假日（休）
    case work   // 调休上班（班）
}

struct CalendarDayInfo: Identifiable, Hashable {
    let id: String
    let date: Date
    let year: Int
    let month: Int
    let day: Int
    let isCurrentMonth: Bool
    let isToday: Bool
    let isWeekend: Bool
    let weekdayIndex: Int // 1=Sun ... 7=Sat
    let lunarMonthText: String
    let lunarDayText: String
    let isLunarFirstDay: Bool
    let solarTerm: String?
    let festival: String?
    let badge: DayBadgeType
    let yearGanZhi: String
    let zodiac: String
    let monthGanZhi: String
    let dayGanZhi: String

    /// Primary subtitle shown below the Gregorian day number in the grid cell.
    var displaySubtitle: String {
        if let fest = festival { return fest }
        if let term = solarTerm { return term }
        if isLunarFirstDay { return lunarMonthText }
        return lunarDayText
    }

    var isHighlightSubtitle: Bool {
        festival != nil || solarTerm != nil
    }

    var fullLunarString: String {
        "\(lunarMonthText)\(lunarDayText)"
    }

    var weekdayChinese: String {
        let names = ["", "星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
        return names[max(1, min(7, weekdayIndex))]
    }

    var shortWeekdayChinese: String {
        let names = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[max(1, min(7, weekdayIndex))]
    }
}

final class ChineseCalendarEngine {
    static let shared = ChineseCalendarEngine()

    private let gregorian: Calendar
    private let chinese: Calendar
    private let dateKeyFormatter: DateFormatter
    private let cacheLock = NSLock()
    private var dayCache: [String: CalendarDayInfo] = [:]
    private var cachedTodayKey: String = ""

    private let heavenlyStems = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
    private let earthlyBranches = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
    private let zodiacs = ["鼠", "牛", "虎", "兔", "龙", "蛇", "马", "羊", "猴", "鸡", "狗", "猪"]
    private let lunarMonths = ["", "正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
    private let lunarDays = [
        "", "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
    ]

    // 24 Solar Terms ordered starting from 小寒 (index 0, Jan ~5)
    private let solarTermNames = [
        "小寒", "大寒", "立春", "雨水", "惊蛰", "春分",
        "清明", "谷雨", "立夏", "小满", "芒种", "夏至",
        "小暑", "大暑", "立秋", "处暑", "白露", "秋分",
        "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"
    ]

    // Base C values for 21st century (2000-2099) for accurate solar term day calculation:
    // day = floor(Y * 0.2422 + C) - floor((Y - 1) / 4)  (for Jan/Feb terms: floor(Y/4) adjustment)
    private let termC21: [Double] = [
        5.4055, 20.12, 3.87, 18.73, 5.63, 20.646,
        4.81, 20.1, 5.52, 21.04, 5.678, 21.37,
        7.108, 22.83, 7.5, 23.13, 7.646, 23.042,
        8.318, 23.438, 7.438, 22.36, 7.18, 21.94
    ]

    // Official Chinese statutory holidays (休) for 2024 - 2027
    private let restDays: Set<String> = [
        // 2024
        "2024-01-01",
        "2024-02-10", "2024-02-11", "2024-02-12", "2024-02-13", "2024-02-14", "2024-02-15", "2024-02-16", "2024-02-17",
        "2024-04-04", "2024-04-05", "2024-04-06",
        "2024-05-01", "2024-05-02", "2024-05-03", "2024-05-04", "2024-05-05",
        "2024-06-08", "2024-06-09", "2024-06-10",
        "2024-09-15", "2024-09-16", "2024-09-17",
        "2024-10-01", "2024-10-02", "2024-10-03", "2024-10-04", "2024-10-05", "2024-10-06", "2024-10-07",
        // 2025
        "2025-01-01",
        "2025-01-28", "2025-01-29", "2025-01-30", "2025-01-31", "2025-02-01", "2025-02-02", "2025-02-03", "2025-02-04",
        "2025-04-04", "2025-04-05", "2025-04-06",
        "2025-05-01", "2025-05-02", "2025-05-03", "2025-05-04", "2025-05-05",
        "2025-05-31", "2025-06-01", "2025-06-02",
        "2025-10-01", "2025-10-02", "2025-10-03", "2025-10-04", "2025-10-05", "2025-10-06", "2025-10-07", "2025-10-08",
        // 2026
        "2026-01-01", "2026-01-02", "2026-01-03",
        "2026-02-15", "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-21", "2026-02-22", "2026-02-23",
        "2026-04-04", "2026-04-05", "2026-04-06",
        "2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04", "2026-05-05",
        "2026-06-19", "2026-06-20", "2026-06-21",
        "2026-09-25", "2026-09-26", "2026-09-27",
        "2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07",
        // 2027
        "2027-01-01", "2027-01-02", "2027-01-03",
        "2027-02-05", "2027-02-06", "2027-02-07", "2027-02-08", "2027-02-09", "2027-02-10", "2027-02-11", "2027-02-12",
        "2027-04-03", "2027-04-04", "2027-04-05",
        "2027-05-01", "2027-05-02", "2027-05-03", "2027-05-04", "2027-05-05",
        "2027-06-09", "2027-06-10", "2027-06-11",
        "2027-09-15", "2027-09-16", "2027-09-17",
        "2027-10-01", "2027-10-02", "2027-10-03", "2027-10-04", "2027-10-05", "2027-10-06", "2027-10-07"
    ]

    // Official Chinese adjusted working weekends (班) for 2024 - 2027
    private let workDays: Set<String> = [
        // 2024
        "2024-02-04", "2024-02-18", "2024-04-07", "2024-04-28", "2024-05-11", "2024-09-14", "2024-09-29", "2024-10-12",
        // 2025
        "2025-01-26", "2025-02-08", "2025-04-27", "2025-09-28", "2025-10-11",
        // 2026
        "2026-01-04", "2026-02-14", "2026-02-28", "2026-05-09", "2026-09-20", "2026-10-10",
        // 2027
        "2027-01-31", "2027-02-14", "2027-05-08", "2027-09-26", "2027-10-09"
    ]

    private let gregorianFestivals: [String: String] = [
        "01-01": "元旦",
        "02-14": "情人节",
        "03-08": "妇女节",
        "03-12": "植树节",
        "04-01": "愚人节",
        "05-01": "劳动节",
        "05-04": "青年节",
        "06-01": "儿童节",
        "07-01": "建党节",
        "08-01": "建军节",
        "09-10": "教师节",
        "10-01": "国庆节",
        "12-24": "平安夜",
        "12-25": "圣诞节"
    ]

    private let lunarFestivals: [String: String] = [
        "1-1": "春节",
        "1-15": "元宵节",
        "2-2": "龙抬头",
        "5-5": "端午节",
        "7-7": "七夕节",
        "7-15": "中元节",
        "8-15": "中秋节",
        "9-9": "重阳节",
        "12-8": "腊八节",
        "12-23": "小年"
    ]

    private init() {
        var g = Calendar(identifier: .gregorian)
        g.locale = Locale(identifier: "zh_CN")
        g.timeZone = .current
        self.gregorian = g

        var c = Calendar(identifier: .chinese)
        c.locale = Locale(identifier: "zh_CN")
        c.timeZone = .current
        self.chinese = c

        let df = DateFormatter()
        df.calendar = g
        df.dateFormat = "yyyy-MM-dd"
        self.dateKeyFormatter = df
    }

    func invalidateCache() {
        cacheLock.withLock {
            dayCache.removeAll()
        }
    }

    /// Returns start date of week 0 (first week of 2016) aligned to Monday or Sunday.
    func timelineBaseDate(weekStartsMonday: Bool) -> Date {
        var comp = DateComponents()
        comp.year = 2016
        comp.month = 1
        comp.day = 1
        comp.hour = 12
        let jan1 = gregorian.date(from: comp) ?? Date()
        let wd = gregorian.component(.weekday, from: jan1)
        let offset = weekStartsMonday ? ((wd + 5) % 7) : (wd - 1)
        return gregorian.date(byAdding: .day, value: -offset, to: jan1) ?? jan1
    }

    /// Returns the week index (0..1200) containing the given date.
    func weekIndex(for date: Date, weekStartsMonday: Bool) -> Int {
        let base = timelineBaseDate(weekStartsMonday: weekStartsMonday)
        let days = daysDifference(from: base, to: date)
        return max(0, days / 7)
    }

    /// Returns the week index of the 1st day of (year, month).
    func firstWeekIndex(year: Int, month: Int, weekStartsMonday: Bool) -> Int {
        var comp = DateComponents()
        comp.year = year
        comp.month = month
        comp.day = 1
        comp.hour = 12
        let first = gregorian.date(from: comp) ?? Date()
        return weekIndex(for: first, weekStartsMonday: weekStartsMonday)
    }

    /// Returns the 7 days of a given continuous weekIndex, with `isCurrentMonth` relative to `activeMonth`.
    func weekDays(weekIndex: Int, activeYear: Int, activeMonth: Int, weekStartsMonday: Bool) -> [CalendarDayInfo] {
        let base = timelineBaseDate(weekStartsMonday: weekStartsMonday)
        guard let weekStart = gregorian.date(byAdding: .day, value: weekIndex * 7, to: base) else { return [] }
        return (0..<7).compactMap { offset in
            guard let d = gregorian.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            return dayInfo(for: d, referenceYear: activeYear, referenceMonth: activeMonth)
        }
    }

    /// Returns the (year, month) of the representative mid-week day (index +3) for a given weekIndex.
    func yearMonth(forWeekIndex weekIndex: Int, weekStartsMonday: Bool) -> (year: Int, month: Int) {
        let base = timelineBaseDate(weekStartsMonday: weekStartsMonday)
        let mid = gregorian.date(byAdding: .day, value: weekIndex * 7 + 3, to: base) ?? base
        return (gregorian.component(.year, from: mid), gregorian.component(.month, from: mid))
    }

    func dayInfo(for date: Date, referenceYear: Int? = nil, referenceMonth: Int? = nil) -> CalendarDayInfo {
        let gComp = gregorian.dateComponents([.year, .month, .day, .weekday], from: date)
        let year = gComp.year ?? 2026
        let month = gComp.month ?? 1
        let day = gComp.day ?? 1
        let key = String(format: "%04d-%02d-%02d", year, month, day)

        let todayKey = dateKeyFormatter.string(from: Date())
        let baseInfo: CalendarDayInfo = cacheLock.withLock {
            if cachedTodayKey != todayKey {
                dayCache.removeAll()
                cachedTodayKey = todayKey
            }
            if let hit = dayCache[key] {
                return hit
            }
            let built = buildBaseDayInfo(date: date, year: year, month: month, day: day, weekday: gComp.weekday ?? 1, key: key)
            dayCache[key] = built
            return built
        }

        let isCurMonth: Bool
        if let ry = referenceYear, let rm = referenceMonth {
            isCurMonth = (year == ry && month == rm)
        } else if let rm = referenceMonth {
            isCurMonth = (month == rm)
        } else {
            isCurMonth = true
        }

        if baseInfo.isCurrentMonth == isCurMonth {
            return baseInfo
        }
        return CalendarDayInfo(
            id: baseInfo.id,
            date: baseInfo.date,
            year: baseInfo.year,
            month: baseInfo.month,
            day: baseInfo.day,
            isCurrentMonth: isCurMonth,
            isToday: baseInfo.isToday,
            isWeekend: baseInfo.isWeekend,
            weekdayIndex: baseInfo.weekdayIndex,
            lunarMonthText: baseInfo.lunarMonthText,
            lunarDayText: baseInfo.lunarDayText,
            isLunarFirstDay: baseInfo.isLunarFirstDay,
            solarTerm: baseInfo.solarTerm,
            festival: baseInfo.festival,
            badge: baseInfo.badge,
            yearGanZhi: baseInfo.yearGanZhi,
            zodiac: baseInfo.zodiac,
            monthGanZhi: baseInfo.monthGanZhi,
            dayGanZhi: baseInfo.dayGanZhi
        )
    }

    private func buildBaseDayInfo(date: Date, year: Int, month: Int, day: Int, weekday: Int, key: String) -> CalendarDayInfo {
        let isToday = gregorian.isDateInToday(date)
        let isCurrentMonth = true
        let isWeekend = (weekday == 1 || weekday == 7)

        // Lunar components
        let cComp = chinese.dateComponents([.era, .year, .month, .day, .isLeapMonth], from: date)
        let lMonth = max(1, min(12, cComp.month ?? 1))
        let lDay = max(1, min(30, cComp.day ?? 1))
        let isLeap = cComp.isLeapMonth ?? false
        let lMonthStr = (isLeap ? "闰" : "") + lunarMonths[lMonth]
        let lDayStr = lunarDays[lDay]

        // Year GanZhi & Zodiac based on Chinese lunar year cycle (year 1..60)
        let cycleYear = ((cComp.year ?? 1) - 1 + 60) % 60
        let yearStem = cycleYear % 10
        let yearBranch = cycleYear % 12
        let yearGanZhi = "\(heavenlyStems[yearStem])\(earthlyBranches[yearBranch])年"
        let zodiac = zodiacs[yearBranch]

        // Month GanZhi (five-tiger rule: 甲己之年丙作首...)
        let monthStemStart = (yearStem % 5) * 2 + 2
        let monthStem = (monthStemStart + (lMonth - 1)) % 10
        let monthBranch = (lMonth + 1) % 12 // 正月=寅(2)
        let monthGanZhi = "\(heavenlyStems[monthStem])\(earthlyBranches[monthBranch])月"

        // Day GanZhi via Julian Day Number (JDN 0 = 癸丑; verified against 2000-01-01 = 戊午, JDN=2451545 -> (2451545+49)%60=54=戊午)
        let jdn = julianDayNumber(year: year, month: month, day: day)
        let dayCycle = (jdn + 49) % 60
        let dayGanZhi = "\(heavenlyStems[dayCycle % 10])\(earthlyBranches[dayCycle % 12])日"

        // Solar term
        let term = solarTerm(year: year, month: month, day: day)

        // Festival priority: 除夕 -> Lunar Festival -> Qingming -> Gregorian Festival
        var festival: String? = nil
        if !isLeap {
            // Check 除夕 (next day is 正月初一)
            if let tomorrow = gregorian.date(byAdding: .day, value: 1, to: date) {
                let tc = chinese.dateComponents([.month, .day, .isLeapMonth], from: tomorrow)
                if tc.month == 1 && tc.day == 1 && !(tc.isLeapMonth ?? false) {
                    festival = "除夕"
                }
            }
            if festival == nil {
                festival = lunarFestivals["\(lMonth)-\(lDay)"]
            }
        }
        if festival == nil && term == "清明" {
            festival = "清明节"
        }
        if festival == nil {
            let mmdd = String(format: "%02d-%02d", month, day)
            festival = gregorianFestivals[mmdd]
        }

        // Statutory badge: prefer online synced holiday-cn data for this year, fall back to built-in 2024-2027 table
        let badge: DayBadgeType
        if let syncedBadge = HolidaySyncService.shared.remoteBadge(year: year, dateKey: key) {
            badge = syncedBadge
        } else if restDays.contains(key) {
            badge = .rest
        } else if workDays.contains(key) {
            badge = .work
        } else {
            badge = .none
        }

        return CalendarDayInfo(
            id: key,
            date: date,
            year: year,
            month: month,
            day: day,
            isCurrentMonth: isCurrentMonth,
            isToday: isToday,
            isWeekend: isWeekend,
            weekdayIndex: weekday,
            lunarMonthText: lMonthStr,
            lunarDayText: lDayStr,
            isLunarFirstDay: lDay == 1,
            solarTerm: term,
            festival: festival,
            badge: badge,
            yearGanZhi: yearGanZhi,
            zodiac: zodiac,
            monthGanZhi: monthGanZhi,
            dayGanZhi: dayGanZhi
        )
    }

    /// Generates a 42-day (6x7) grid for a given year & month.
    func monthGrid(year: Int, month: Int, weekStartsMonday: Bool) -> [CalendarDayInfo] {
        var firstComp = DateComponents()
        firstComp.year = year
        firstComp.month = month
        firstComp.day = 1
        firstComp.hour = 12
        guard let firstDate = gregorian.date(from: firstComp) else { return [] }

        let firstWeekday = gregorian.component(.weekday, from: firstDate) // 1=Sun..7=Sat
        let leadingOffset: Int
        if weekStartsMonday {
            leadingOffset = (firstWeekday + 5) % 7 // Mon->0, Tue->1, ..., Sun->6
        } else {
            leadingOffset = firstWeekday - 1       // Sun->0, Mon->1, ..., Sat->6
        }

        guard let gridStart = gregorian.date(byAdding: .day, value: -leadingOffset, to: firstDate) else { return [] }
        return (0..<42).compactMap { offset in
            guard let d = gregorian.date(byAdding: .day, value: offset, to: gridStart) else { return nil }
            return dayInfo(for: d, referenceMonth: month)
        }
    }

    /// Finds the next upcoming major holiday or solar term relative to `from`.
    func nextHighlight(from date: Date) -> (name: String, daysAway: Int)? {
        let start = gregorian.startOfDay(for: date)
        for offset in 0...60 {
            guard let d = gregorian.date(byAdding: .day, value: offset, to: start) else { continue }
            let info = dayInfo(for: d)
            if let f = info.festival {
                return (f, offset)
            }
            if let t = info.solarTerm {
                return (t, offset)
            }
        }
        return nil
    }

    func daysDifference(from today: Date, to target: Date) -> Int {
        let a = gregorian.startOfDay(for: today)
        let b = gregorian.startOfDay(for: target)
        return gregorian.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// Computes total days, Chinese working days (counting adjusted 班 workdays, excluding 休 holidays), and rest days in an inclusive date range.
    func rangeStats(from d1: Date, to d2: Date) -> (total: Int, workdays: Int, restdays: Int) {
        let start = gregorian.startOfDay(for: min(d1, d2))
        let end = gregorian.startOfDay(for: max(d1, d2))
        var cursor = start
        var total = 0
        var work = 0
        var rest = 0
        var guardLimit = 0
        while cursor <= end && guardLimit < 1500 {
            let info = dayInfo(for: cursor)
            total += 1
            let isWorkday: Bool
            switch info.badge {
            case .work: isWorkday = true
            case .rest: isWorkday = false
            case .none: isWorkday = !info.isWeekend
            }
            if isWorkday { work += 1 } else { rest += 1 }
            guard let next = gregorian.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
            guardLimit += 1
        }
        return (total, work, rest)
    }

    /// ISO week number (1..53) for a given date.
    func weekOfYear(for date: Date) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = .current
        return iso.component(.weekOfYear, from: date)
    }

    /// Builds grouped annual statutory holiday periods (元旦/春节/清明/劳动节/端午/中秋/国庆) for a given year.
    func annualHolidaySummaries(for year: Int) -> [HolidayPeriodSummary] {
        let synced = HolidaySyncService.shared.remoteYearData(year: year)
        let yearPrefix = String(format: "%04d-", year)
        let yearRest: [String]
        let yearWork: [String]
        let nameMap: [String: String]

        if let s = synced {
            yearRest = s.rest.sorted()
            yearWork = s.work.sorted()
            nameMap = s.names
        } else {
            yearRest = restDays.filter { $0.hasPrefix(yearPrefix) }.sorted()
            yearWork = workDays.filter { $0.hasPrefix(yearPrefix) }.sorted()
            nameMap = [:]
        }

        guard !yearRest.isEmpty else { return [] }

        // Group consecutive rest days into holiday periods
        var groups: [[Date]] = []
        for key in yearRest {
            guard let d = dateKeyFormatter.date(from: key) else { continue }
            if var last = groups.last,
               let prev = last.last,
               daysDifference(from: prev, to: d) == 1 {
                last.append(d)
                groups[groups.count - 1] = last
            } else {
                groups.append([d])
            }
        }

        let workDates: [(String, Date)] = yearWork.compactMap { k in
            guard let d = dateKeyFormatter.date(from: k) else { return nil }
            return (k, d)
        }

        let today = Date()
        let shortDF = DateFormatter()
        shortDF.dateFormat = "M/d"

        return groups.compactMap { dates in
            guard let first = dates.first, let last = dates.last else { return nil }
            let firstKey = dateKeyFormatter.string(from: first)
            // Determine name from synced holiday-cn names, or infer from festivals inside the range
            var resolvedName = ""
            for d in dates {
                let k = dateKeyFormatter.string(from: d)
                if let n = nameMap[k], !n.isEmpty {
                    resolvedName = n
                    break
                }
            }
            if resolvedName.isEmpty {
                for d in dates {
                    let info = dayInfo(for: d)
                    if let f = info.festival {
                        resolvedName = f
                        break
                    }
                }
            }
            if resolvedName.isEmpty { resolvedName = "法定假日" }

            // Attach nearby adjusted workdays (within 10 days before/after or matching name)
            let nearbyWork = workDates.filter { (k, wd) in
                if let wn = nameMap[k], !wn.isEmpty, wn == resolvedName { return true }
                let diffBefore = daysDifference(from: wd, to: first)
                let diffAfter = daysDifference(from: last, to: wd)
                return (diffBefore > 0 && diffBefore <= 10) || (diffAfter > 0 && diffAfter <= 10)
            }.map { shortDF.string(from: $0.1) }

            return HolidayPeriodSummary(
                id: firstKey,
                name: resolvedName,
                startDate: first,
                endDate: last,
                restDayCount: dates.count,
                adjustedWorkdays: nearbyWork,
                daysFromToday: daysDifference(from: today, to: first)
            )
        }
    }

    private func solarTerm(year: Int, month: Int, day: Int) -> String? {
        guard year >= 2000 && year <= 2099 else { return nil }
        let idx1 = (month - 1) * 2
        let idx2 = idx1 + 1
        if day == solarTermDay(year: year, index: idx1) {
            return solarTermNames[idx1]
        }
        if day == solarTermDay(year: year, index: idx2) {
            return solarTermNames[idx2]
        }
        return nil
    }

    private func solarTermDay(year: Int, index: Int) -> Int {
        let y = year % 100
        let c = termC21[index]
        let leapCount = (index == 0 || index == 1) ? ((y - 1) / 4) : (y / 4)
        var d = Int(floor(Double(y) * 0.2422 + c)) - leapCount
        // Known 21st-century 1-day formula corrections
        let corrections: [String: Int] = [
            "2019-0": -1, "2082-1": 1, "2026-3": -1,
            "2084-5": 1, "2008-9": 1, "2002-10": 1,
            "2016-12": 1, "2022-14": 1, "2027-16": 1,
            "2042-17": 1, "2089-20": 1, "2021-23": -1
        ]
        if let delta = corrections["\(year)-\(index)"] {
            d += delta
        }
        return d
    }

    private func julianDayNumber(year: Int, month: Int, day: Int) -> Int {
        let a = (14 - month) / 12
        let y = year + 4800 - a
        let m = month + 12 * a - 3
        return day + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
    }
}
