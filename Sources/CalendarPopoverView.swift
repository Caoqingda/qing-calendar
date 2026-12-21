import SwiftUI
import AppKit

struct CalendarPopoverView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var weather = WeatherService.shared
    @ObservedObject var holidaySync = HolidaySyncService.shared
    @ObservedObject var eventService = CalendarEventService.shared
    @ObservedObject var larkService = LarkCalendarService.shared

    @State private var displayYear: Int
    @State private var displayMonth: Int
    @State private var selectedDate: Date
    @State private var rangeEndDate: Date? = nil
    @State private var now: Date = Date()
    @State private var hoveredDayID: String? = nil
    @State private var showMonthPicker = false
    @State private var showHolidayOverview = false
    @State private var holidayOverviewYear: Int
    @State private var showWeatherForecast = false
    @State private var scrollTargetWeek: Int? = nil
    @State private var suppressScrollMonthSyncUntil: TimeInterval = 0
    @State private var toastMessage: String? = nil
    @State private var toastWorkItem: DispatchWorkItem? = nil

    @State private var showQuickAdd = false
    @State private var newEventTitle = ""
    @State private var newEventAllDay = false
    @State private var newEventHour = 10
    @State private var newEventMinute = 0
    @State private var newEventCalendarID = ""

    let onOpenSettings: () -> Void
    let onTogglePin: () -> Void
    let onClosePopover: () -> Void

    private let engine = ChineseCalendarEngine.shared
    private let calendarRed = Color(hex: 0xD63333)
    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let totalTimelineWeeks = 1252 // 2016-01 through 2039-12 (~24 years of continuous infinite scroll)
    private let weekRowHeight: CGFloat = 46
    private let weekRowSpacing: CGFloat = 1.5

    init(
        onOpenSettings: @escaping () -> Void,
        onTogglePin: @escaping () -> Void,
        onClosePopover: @escaping () -> Void
    ) {
        let today = Date()
        let cal = Calendar(identifier: .gregorian)
        let y = cal.component(.year, from: today)
        let m = cal.component(.month, from: today)
        _displayYear = State(initialValue: y)
        _displayMonth = State(initialValue: m)
        _holidayOverviewYear = State(initialValue: y)
        _selectedDate = State(initialValue: today)
        self.onOpenSettings = onOpenSettings
        self.onTogglePin = onTogglePin
        self.onClosePopover = onClosePopover
    }

    private var leftPaneWidth: CGFloat {
        settings.showWeekNumbers ? 396 : 372
    }

    private var totalWidth: CGFloat {
        leftPaneWidth + 148
    }

    private var totalHeight: CGFloat {
        settings.hasAgendaStrip ? 474 : 394
    }

    private func mergedEvents(forDayKey key: String) -> [CalendarEventItem] {
        var combined: [CalendarEventItem] = []
        if settings.showSystemEvents && eventService.isAuthorized {
            combined.append(contentsOf: eventService.events(forDayKey: key))
        }
        if settings.showLarkEvents {
            combined.append(contentsOf: larkService.events(forDayKey: key))
        }
        if combined.count > 1 {
            combined.sort { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.startDate != b.startDate { return a.startDate < b.startDate }
                return a.title < b.title
            }
        }
        return combined
    }

    private var weekdayHeaders: [String] {
        settings.weekStartsMonday
            ? ["一", "二", "三", "四", "五", "六", "日"]
            : ["日", "一", "二", "三", "四", "五", "六"]
    }

    private var selectedInfo: CalendarDayInfo {
        engine.dayInfo(for: selectedDate, referenceYear: displayYear, referenceMonth: displayMonth)
    }

    private var activeRangeStats: (total: Int, workdays: Int, restdays: Int)? {
        guard let end = rangeEndDate else { return nil }
        return engine.rangeStats(from: selectedDate, to: end)
    }

    private var timeString: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: now)
    }

    private var secondString: String {
        let f = DateFormatter()
        f.dateFormat = ":ss"
        return f.string(from: now)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                leftCalendarPane
                    .frame(width: leftPaneWidth)
                rightInfoCard
                    .frame(width: 148)
            }

            if let msg = toastMessage {
                Text(msg)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.78))
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    .padding(.bottom, 42)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: totalWidth, height: totalHeight)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            eventService.loadEvents(year: displayYear, month: displayMonth)
            if settings.showLarkEvents {
                larkService.loadEvents(year: displayYear, month: displayMonth)
            }
        }
        .onReceive(clockTimer) { tick in
            now = tick
        }
        .onReceive(NotificationCenter.default.publisher(for: .qingCalendarJumpToToday)) { _ in
            jumpToToday()
        }
        .onChange(of: displayYear) { _, newYear in
            holidaySync.ensureYearSynced(newYear)
            eventService.loadEvents(year: newYear, month: displayMonth)
            if settings.showLarkEvents {
                larkService.loadEvents(year: newYear, month: displayMonth)
            }
        }
        .onChange(of: displayMonth) { _, newMonth in
            eventService.loadEvents(year: displayYear, month: newMonth)
            if settings.showLarkEvents {
                larkService.loadEvents(year: displayYear, month: newMonth)
            }
        }
        .onChange(of: settings.showLarkEvents) { _, enabled in
            if enabled {
                larkService.loadEvents(year: displayYear, month: displayMonth, force: true)
            }
        }
    }

    // MARK: - Left Calendar Pane

    private var leftCalendarPane: some View {
        VStack(spacing: 0) {
            // Top Colored Header Bar (<< < 2026年12月 ⌄ > >> centered + 返回今天)
            HStack(spacing: 0) {
                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    Button(action: { shiftYear(by: -1) }) {
                        Image(systemName: "chevron.left.2")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.92))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("上一年")

                    Button(action: { shiftMonth(by: -1) }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.95))
                            .frame(width: 25, height: 25)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("上个月 (⌘←)")

                    Button(action: { showMonthPicker.toggle() }) {
                        HStack(spacing: 4) {
                            Text(String(format: "%d年%02d月", displayYear, displayMonth))
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .opacity(0.88)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showMonthPicker, arrowEdge: .bottom) {
                        monthYearPickerPopover
                    }

                    Button(action: { shiftMonth(by: 1) }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.95))
                            .frame(width: 25, height: 25)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("下个月 (⌘→)")

                    Button(action: { shiftYear(by: 1) }) {
                        Image(systemName: "chevron.right.2")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.92))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("下一年")
                }

                Spacer(minLength: 8)

                Button(action: jumpToToday) {
                    Text("返回今天")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.22))
                        .overlay(
                            Capsule().stroke(Color.white.opacity(0.3), lineWidth: 0.7)
                        )
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("返回今天 (空格)")
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(settings.theme.headerGradient)

            // Weekday Header Row (with optional ISO week column)
            HStack(spacing: 1.5) {
                if settings.showWeekNumbers {
                    Text("周")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.65))
                        .frame(width: 22)
                }
                ForEach(Array(weekdayHeaders.enumerated()), id: \.offset) { idx, label in
                    let isWeekendCol = settings.weekStartsMonday ? (idx >= 5) : (idx == 0 || idx == 6)
                    Text("周\(label)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(isWeekendCol ? calendarRed : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 7)
            .padding(.bottom, 4)

            // Continuous Infinite Week-by-Week Scrollable Calendar (Native 120Hz NSScrollView physics)
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: weekRowSpacing) {
                        ForEach(0..<totalTimelineWeeks, id: \.self) { wkIdx in
                            weekRowView(weekIndex: wkIdx)
                                .id(wkIdx)
                        }
                    }
                    .background(
                        ContinuousScrollObserver(
                            rowPitch: weekRowHeight + weekRowSpacing,
                            onCenterWeekChanged: { centerWeek in
                                handleContinuousScrollCenterWeek(centerWeek)
                            }
                        )
                    )
                }
                .frame(height: weekRowHeight * 6 + weekRowSpacing * 5)
                .padding(.horizontal, 8)
                .onAppear {
                    let initialWeek = engine.firstWeekIndex(
                        year: displayYear,
                        month: displayMonth,
                        weekStartsMonday: settings.weekStartsMonday
                    )
                    suppressScrollMonthSyncUntil = ProcessInfo.processInfo.systemUptime + 0.35
                    scrollProxy.scrollTo(initialWeek, anchor: .top)
                }
                .onChange(of: scrollTargetWeek) { _, target in
                    guard let target else { return }
                    suppressScrollMonthSyncUntil = ProcessInfo.processInfo.systemUptime + 0.40
                    withAnimation(.easeInOut(duration: 0.24)) {
                        scrollProxy.scrollTo(target, anchor: .top)
                    }
                    DispatchQueue.main.async {
                        scrollTargetWeek = nil
                    }
                }
                .onChange(of: settings.weekStartsMonday) { _, newStartsMonday in
                    let target = engine.firstWeekIndex(
                        year: displayYear,
                        month: displayMonth,
                        weekStartsMonday: newStartsMonday
                    )
                    suppressScrollMonthSyncUntil = ProcessInfo.processInfo.systemUptime + 0.35
                    scrollProxy.scrollTo(target, anchor: .top)
                }
            }
            .overlay(
                KeyboardNavigationOverlayView(
                    onStepMonth: { delta in shiftMonth(by: delta) },
                    onMoveDay: { delta in moveSelectedDay(by: delta) },
                    onJumpToday: { jumpToToday() },
                    onEscape: { handleEscape() },
                    onCopySelected: { copyDate(selectedInfo, format: .iso) }
                )
            )

            Spacer(minLength: 3)

            // Compact Agenda Strip (Feishu / System Calendar Events)
            if settings.hasAgendaStrip {
                Divider()
                    .opacity(0.4)
                agendaStrip
                    .padding(.horizontal, 12)
                    .frame(height: 78)
            }

            Divider()
                .opacity(0.45)

            // Bottom Quick Theme Switcher, Range Stats & Settings Bar
            HStack(spacing: 6) {
                ForEach(CalendarTheme.allCases) { theme in
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            settings.theme = theme
                        }
                    }) {
                        ZStack {
                            Circle()
                                .fill(theme.primaryColor)
                                .frame(width: 14, height: 14)
                            if settings.theme == theme {
                                Circle()
                                    .stroke(Color.primary.opacity(0.65), lineWidth: 1.5)
                                    .frame(width: 18, height: 18)
                            }
                        }
                        .frame(width: 19, height: 19)
                    }
                    .buttonStyle(.plain)
                    .help(theme.displayName)
                }

                Spacer()

                Text("Shift+点击算区间")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary.opacity(0.65))
                    .lineLimit(1)

                Button(action: onOpenSettings) {
                    HStack(spacing: 3) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11))
                        Text("设置")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
        }
    }

    private func weekRowView(weekIndex: Int) -> some View {
        let days = engine.weekDays(
            weekIndex: weekIndex,
            activeYear: displayYear,
            activeMonth: displayMonth,
            weekStartsMonday: settings.weekStartsMonday
        )
        return HStack(spacing: 1.5) {
            if settings.showWeekNumbers, days.count >= 4 {
                let wk = engine.weekOfYear(for: days[3].date)
                Text("W\(wk)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary.opacity(0.55))
                    .frame(width: 22, height: weekRowHeight)
            }
            ForEach(days) { day in
                dayCell(day)
            }
        }
        .frame(height: weekRowHeight)
    }

    private func handleContinuousScrollCenterWeek(_ centerWeek: Int) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        guard nowUptime >= suppressScrollMonthSyncUntil else { return }
        let clamped = max(0, min(totalTimelineWeeks - 1, centerWeek))
        let ym = engine.yearMonth(forWeekIndex: clamped, weekStartsMonday: settings.weekStartsMonday)
        if ym.year != displayYear || ym.month != displayMonth {
            displayYear = ym.year
            displayMonth = ym.month
        }
    }

    private func isDateInActiveRange(_ date: Date) -> Bool {
        guard let end = rangeEndDate else { return false }
        let cal = Calendar(identifier: .gregorian)
        let d = cal.startOfDay(for: date)
        let a = cal.startOfDay(for: min(selectedDate, end))
        let b = cal.startOfDay(for: max(selectedDate, end))
        return d >= a && d <= b
    }

    private func isRangeEndpoint(_ date: Date) -> Bool {
        guard let end = rangeEndDate else { return false }
        let cal = Calendar(identifier: .gregorian)
        return cal.isDate(date, inSameDayAs: selectedDate) || cal.isDate(date, inSameDayAs: end)
    }

    private func dayCell(_ day: CalendarDayInfo) -> some View {
        let cal = Calendar(identifier: .gregorian)
        let isSelected = cal.isDate(day.date, inSameDayAs: selectedDate)
        let inRange = isDateInActiveRange(day.date)
        let isEndpoint = isRangeEndpoint(day.date)
        let isHovered = hoveredDayID == day.id
        let theme = settings.theme

        let primaryTextColor: Color = {
            if day.isToday {
                return .white
            }
            if !day.isCurrentMonth {
                return day.isWeekend
                    ? calendarRed.opacity(0.58)
                    : Color.primary.opacity(0.50)
            }
            if day.isWeekend {
                return calendarRed
            }
            return Color.primary
        }()

        let subtitleColor: Color = {
            if day.isToday {
                return .white.opacity(0.95)
            }
            if !day.isCurrentMonth {
                return day.isHighlightSubtitle
                    ? calendarRed.opacity(0.75)
                    : Color.primary.opacity(0.46)
            }
            if day.isHighlightSubtitle {
                return calendarRed
            }
            return Color.secondary.opacity(0.9)
        }()

        let cellBackground: Color = {
            if day.isToday {
                return theme.primaryColor
            }
            if isEndpoint {
                return theme.primaryColor.opacity(0.20)
            }
            if inRange {
                return theme.primaryColor.opacity(0.10)
            }
            if isSelected {
                return theme.primaryColor.opacity(0.14)
            }
            if day.badge == .rest {
                return Color(hex: 0xEF4444).opacity(day.isCurrentMonth ? 0.09 : 0.07)
            }
            if day.badge == .work {
                return Color.primary.opacity(day.isCurrentMonth ? 0.07 : 0.05)
            }
            if isHovered {
                return Color.primary.opacity(0.06)
            }
            return Color.clear
        }()

        return Button(action: {
            let shiftHeld = NSEvent.modifierFlags.contains(.shift)
            if shiftHeld && !cal.isDate(day.date, inSameDayAs: selectedDate) {
                rangeEndDate = day.date
            } else {
                rangeEndDate = nil
                selectedDate = day.date
            }
            if !day.isCurrentMonth {
                scrollToMonth(year: day.year, month: day.month)
            }
        }) {
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0.5) {
                    Text("\(day.day)")
                        .font(.system(size: 17, weight: day.isToday ? .bold : .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(primaryTextColor)
                        .offset(x: day.badge != .none && day.day >= 10 ? 3.5 : 0)

                    Text(day.displaySubtitle)
                        .font(.system(size: 11.5, weight: day.isHighlightSubtitle ? .semibold : .regular))
                        .foregroundColor(subtitleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    // Tiny colored event dots when day has calendar events
                    if settings.hasAgendaStrip {
                        let evs = mergedEvents(forDayKey: day.id)
                        if !evs.isEmpty {
                            HStack(spacing: 2.5) {
                                ForEach(Array(evs.prefix(3).enumerated()), id: \.offset) { _, ev in
                                    Circle()
                                        .fill(day.isToday ? Color.white.opacity(0.95) : ev.color)
                                        .frame(width: 3.8, height: 3.8)
                                }
                            }
                            .padding(.top, 0.5)
                        } else {
                            Spacer().frame(height: 4.3)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: weekRowHeight)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(cellBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(
                            ((isSelected || isEndpoint) && !day.isToday) ? theme.primaryColor : Color.clear,
                            lineWidth: 1.5
                        )
                )

                // Month-start micro badge (e.g. "1月", "2月") on top-right of the 1st day for effortless continuous scrolling
                if day.day == 1 {
                    HStack {
                        Spacer()
                        Text("\(day.month)月")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(day.isToday ? .white.opacity(0.92) : calendarRed.opacity(day.isCurrentMonth ? 0.85 : 0.68))
                            .padding(.top, 2)
                            .padding(.trailing, 3)
                    }
                }

                // Classic Chinese calendar badge: crisp non-overlapping 红底白字「休」/ 灰底白字「班」
                if day.badge != .none {
                    Text(day.badge == .rest ? "休" : "班")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 14, height: 14)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(day.badge == .rest ? Color(hex: 0xE5484D) : Color(hex: 0x6B7280))
                        )
                        .opacity(day.isCurrentMonth ? 1.0 : 0.85)
                        .padding(.top, 1.5)
                        .padding(.leading, 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("复制 \(day.id)") {
                copyDate(day, format: .iso)
            }
            Button("复制 \(String(day.year))年\(day.month)月\(day.day)日 \(day.shortWeekdayChinese)") {
                copyDate(day, format: .chinese)
            }
            Button("复制 农历\(day.fullLunarString)") {
                copyDate(day, format: .lunar)
            }
            Button("复制 完整日期与干支") {
                copyDate(day, format: .full)
            }
            Divider()
            Button("设为止日（计算间隔与工作日）") {
                if cal.isDate(day.date, inSameDayAs: selectedDate) {
                    rangeEndDate = nil
                } else {
                    rangeEndDate = day.date
                }
            }
        }
        .onHover { inside in
            hoveredDayID = inside ? day.id : (hoveredDayID == day.id ? nil : hoveredDayID)
        }
    }

    // MARK: - Right Compact Signature Gradient Info Card

    private var rightInfoCard: some View {
        let info = selectedInfo
        let theme = settings.theme

        return ZStack {
            theme.sidePanelGradient

            VStack(spacing: 0) {
                // Top: Live Clock + Pin button
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(timeString)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                    Text(secondString)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white.opacity(0.75))

                    Spacer(minLength: 2)

                    Button(action: {
                        settings.pinPopover.toggle()
                        onTogglePin()
                    }) {
                        Image(systemName: settings.pinPopover ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(settings.pinPopover ? 1.0 : 0.65))
                            .rotationEffect(.degrees(settings.pinPopover ? 0 : 45))
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(settings.pinPopover ? 0.25 : 0.1))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(settings.pinPopover ? "已固定弹窗（点击取消）" : "固定弹窗不自动收起")
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)

                // Weekday & Selected Date Subtitle
                Text("\(String(info.year))年\(info.month)月 · \(info.weekdayChinese)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 8)
                    .padding(.top, 10)

                // Iconic Big Day Tile (click to copy selected date!)
                Button(action: { copyDate(info, format: .iso) }) {
                    Text("\(info.day)")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.dayBadgeTextColor)
                        .frame(width: 68, height: 68)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(theme.dayBadgeBackground)
                                .shadow(color: Color.black.opacity(0.18), radius: 7, x: 0, y: 3)
                        )
                }
                .buttonStyle(.plain)
                .help("点击复制 \(info.id)")
                .padding(.top, 10)

                // Lunar & GanZhi Info
                VStack(spacing: 4) {
                    Text("农历 \(info.fullLunarString)")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)

                    Text("\(info.yearGanZhi)【\(info.zodiac)年】")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.88))

                    Text("\(info.monthGanZhi)  \(info.dayGanZhi)")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.82))
                }
                .padding(.top, 11)

                // Clickable Holiday / Solar Term Pill -> Opens Annual Statutory Holiday Overview
                if let tag = highlightTag(for: info) {
                    Button(action: {
                        holidayOverviewYear = displayYear
                        holidaySync.ensureYearSynced(displayYear)
                        showHolidayOverview.toggle()
                    }) {
                        HStack(spacing: 3) {
                            Text(tag)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(.white.opacity(0.75))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.2))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击查看全年法定假期安排并一键跳转")
                    .popover(isPresented: $showHolidayOverview, arrowEdge: .leading) {
                        annualHolidayOverviewPopover
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 9)
                }

                Spacer(minLength: 6)

                // Prominent Relative-Day / Range-Stats Card (placed right in the focal space above weather)
                rightStatusHighlightCard(for: info)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)

                // Live Weather Section (click to expand 5-day forecast)
                if settings.weatherEnabled {
                    Divider()
                        .background(Color.white.opacity(0.25))
                        .padding(.horizontal, 10)

                    weatherBlock
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                } else {
                    Spacer().frame(height: 10)
                }
            }
        }
    }

    private func rightStatusHighlightCard(for info: CalendarDayInfo) -> some View {
        let shortDF: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "M/d"
            return f
        }()
        let highlightGold = Color(hex: 0xFFE57F)

        return Group {
            if let stats = activeRangeStats, let end = rangeEndDate {
                let startD = min(selectedDate, end)
                let endD = max(selectedDate, end)
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        Text("共 \(stats.total) 天")
                            .font(.system(size: 15.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(highlightGold)
                        Spacer(minLength: 2)
                        Button(action: { rangeEndDate = nil }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .help("清除区间选择")
                    }

                    HStack(spacing: 4) {
                        Text("\(stats.workdays)工作日")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("·")
                            .foregroundColor(.white.opacity(0.65))
                        Text("\(stats.restdays)休")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer(minLength: 0)
                    }

                    HStack {
                        Text("\(shortDF.string(from: startD)) → \(shortDF.string(from: endD))")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.82))
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                        )
                )
            } else {
                let diff = engine.daysDifference(from: Date(), to: info.date)
                let wk = engine.weekOfYear(for: info.date)
                VStack(spacing: 2.5) {
                    if diff == 0 {
                        Text("今天 · 第\(wk)周")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundColor(highlightGold)
                            .lineLimit(1)
                    } else {
                        Text(relativeDayText(for: info))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(highlightGold)
                            .lineLimit(1)
                        let span = engine.rangeStats(from: Date(), to: info.date)
                        Text("含 \(span.workdays) 个工作日 · 第\(wk)周")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, diff == 0 ? 6 : 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.white.opacity(0.24), lineWidth: 0.7)
                        )
                )
            }
        }
    }

    private var weatherBlock: some View {
        Group {
            if let w = weather.snapshot {
                Button(action: { showWeatherForecast.toggle() }) {
                    VStack(spacing: 4) {
                        HStack(spacing: 5) {
                            Image(systemName: w.sfSymbol)
                                .font(.system(size: 15))
                                .symbolRenderingMode(.multicolor)
                            Text("\(w.tempC)°C")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                            Text(w.descriptionChinese)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.92))
                                .lineLimit(1)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 8.5))
                                .foregroundColor(.white.opacity(0.75))
                            Text("\(w.city) \(w.minTempC)°~\(w.maxTempC)°")
                                .font(.system(size: 10.5))
                                .foregroundColor(.white.opacity(0.88))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击查看未来 5 天天气预报")
                .popover(isPresented: $showWeatherForecast, arrowEdge: .leading) {
                    weatherForecastPopover(snapshot: w)
                }
            } else {
                Button(action: { weather.refresh(cityOverride: settings.weatherCity) }) {
                    HStack(spacing: 4) {
                        Image(systemName: weather.isLoading ? "arrow.triangle.2.circlepath" : "cloud.sun.fill")
                            .font(.system(size: 11))
                        Text(weather.isLoading ? "获取天气..." : "获取北京天气")
                            .font(.system(size: 11))
                    }
                    .foregroundColor(.white.opacity(0.88))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Feature 2: Annual Statutory Holidays Popover

    private var annualHolidayOverviewPopover: some View {
        let holidays = engine.annualHolidaySummaries(for: holidayOverviewYear)
        let shortDF: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "M/d"
            return f
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: {
                    holidayOverviewYear -= 1
                    holidaySync.ensureYearSynced(holidayOverviewYear)
                }) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)

                Spacer()
                Text("\(String(holidayOverviewYear)) 年法定节假日")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()

                Button(action: {
                    holidayOverviewYear += 1
                    holidaySync.ensureYearSynced(holidayOverviewYear)
                }) {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
            }

            Divider()

            if holidays.isEmpty {
                Text("暂无 \(String(holidayOverviewYear)) 年官方放假数据")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                VStack(spacing: 6) {
                    ForEach(holidays) { h in
                        Button(action: {
                            let cal = Calendar(identifier: .gregorian)
                            let targetY = cal.component(.year, from: h.startDate)
                            let targetM = cal.component(.month, from: h.startDate)
                            selectedDate = h.startDate
                            rangeEndDate = nil
                            scrollToMonth(year: targetY, month: targetM)
                            showHolidayOverview = false
                        }) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(h.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text("放\(h.restDayCount)天")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(Color(hex: 0xE5484D))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color(hex: 0xE5484D).opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                    HStack(spacing: 6) {
                                        let rangeStr = h.restDayCount == 1
                                            ? shortDF.string(from: h.startDate)
                                            : "\(shortDF.string(from: h.startDate))–\(shortDF.string(from: h.endDate))"
                                        Text(rangeStr)
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundColor(.secondary)
                                        if !h.adjustedWorkdays.isEmpty {
                                            Text("调休:\(h.adjustedWorkdays.joined(separator: "、"))")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary.opacity(0.85))
                                                .lineLimit(1)
                                        }
                                    }
                                }

                                Spacer()

                                Text(holidayCountdownLabel(h.daysFromToday))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(h.daysFromToday >= 0 ? settings.theme.accentTextColor : .secondary.opacity(0.7))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 286)
    }

    private func holidayCountdownLabel(_ days: Int) -> String {
        if days == 0 { return "就是今天" }
        if days > 0 { return "\(days)天后" }
        return "已过"
    }

    // MARK: - Feature 6: 5-Day Weather Forecast Popover

    private func weatherForecastPopover(snapshot: WeatherSnapshot) -> some View {
        let items = snapshot.dailyForecast ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "location.fill")
                    .font(.system(size: 11))
                    .foregroundColor(settings.theme.accentTextColor)
                Text("\(snapshot.city) · 未来天气预报")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: { weather.refresh(cityOverride: settings.weatherCity) }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("立即刷新天气")
            }

            Divider()

            if items.isEmpty {
                Button("点击刷新获取未来 5 天预报") {
                    weather.refresh(cityOverride: settings.weatherCity)
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else {
                VStack(spacing: 6) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Text(item.shortDateLabel)
                                .font(.system(size: 12, weight: item.shortDateLabel == "今天" ? .semibold : .regular))
                                .frame(width: 62, alignment: .leading)
                            Image(systemName: item.sfSymbol)
                                .font(.system(size: 14))
                                .symbolRenderingMode(.multicolor)
                                .frame(width: 22)
                            Text(item.descriptionChinese)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(width: 44, alignment: .leading)
                            Spacer()
                            Text("\(item.minTempC)° ~ \(item.maxTempC)°")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 248)
    }

    // MARK: - Compact Agenda Strip & Quick Add Event

    private var agendaStrip: some View {
        let dayEvents = mergedEvents(forDayKey: selectedInfo.id)

        return HStack(spacing: 8) {
            if !settings.showLarkEvents && settings.showSystemEvents && !eventService.isAuthorized {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 13))
                    .foregroundColor(settings.theme.accentTextColor)
                Text("未授权读取系统日历日程")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("授权同步") {
                    eventService.requestAccessIfNeeded()
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.borderedProminent)
                .tint(settings.theme.primaryColor)
                .controlSize(.small)
            } else if dayEvents.isEmpty {
                if settings.showLarkEvents && larkService.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                    Text("正在同步飞书日程...")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                } else if settings.showLarkEvents, let err = larkService.lastError, !settings.showSystemEvents {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(.orange)
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Image(systemName: "calendar")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary.opacity(0.65))
                    Text("\(selectedInfo.month)月\(selectedInfo.day)日 暂无日程")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                agendaActionButtons
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3.5) {
                        ForEach(dayEvents) { ev in
                            agendaEventRow(ev)
                        }
                    }
                    .padding(.vertical, 5)
                }
                agendaActionButtons
            }
        }
    }

    private func agendaEventRow(_ ev: CalendarEventItem) -> some View {
        let tooltip: String = {
            var parts = ["\(ev.timeRangeLabel) \(ev.title)"]
            if let org = ev.organizer, !org.isEmpty {
                parts.append("组织者：\(org)")
            }
            if ev.isLark, ev.appLink != nil {
                parts.append("点击在飞书中查看")
            }
            return parts.joined(separator: " · ")
        }()

        return Button(action: {
            if let link = ev.appLink, let url = URL(string: link) {
                NSWorkspace.shared.open(url)
            }
        }) {
            HStack(spacing: 5) {
                Circle()
                    .fill(ev.color)
                    .frame(width: 5.5, height: 5.5)
                Text(ev.timeRangeLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 72, alignment: .leading)
                Text(ev.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private var agendaActionButtons: some View {
        VStack(spacing: 4) {
            if settings.showLarkEvents {
                Button(action: {
                    larkService.loadEvents(year: displayYear, month: displayMonth, force: true)
                    showToast("正在刷新飞书日程")
                }) {
                    if larkService.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.65)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .help("刷新飞书日程")
            }
            if settings.showSystemEvents && eventService.isAuthorized {
                quickAddButton
            }
        }
    }

    private var quickAddButton: some View {
        Button(action: {
            newEventTitle = ""
            newEventAllDay = false
            newEventHour = max(8, min(22, Calendar.current.component(.hour, from: Date()) + 1))
            newEventMinute = 0
            newEventCalendarID = eventService.preferredDefaultCalendarID() ?? ""
            showQuickAdd.toggle()
        }) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(settings.theme.accentTextColor)
                .frame(width: 24, height: 24)
                .background(settings.theme.primaryColor.opacity(0.12))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help("在 \(selectedInfo.month)月\(selectedInfo.day)日 添加日程")
        .popover(isPresented: $showQuickAdd, arrowEdge: .top) {
            quickAddEventPopover
        }
    }

    private var quickAddEventPopover: some View {
        let writable = eventService.writableCalendars()
        return VStack(alignment: .leading, spacing: 10) {
            Text("新建日程 · \(String(selectedInfo.year))年\(selectedInfo.month)月\(selectedInfo.day)日")
                .font(.system(size: 12.5, weight: .semibold))

            TextField("输入日程标题（回车保存）", text: $newEventTitle)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitQuickEvent() }

            HStack(spacing: 8) {
                Toggle("全天", isOn: $newEventAllDay)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                if !newEventAllDay {
                    Picker("", selection: $newEventHour) {
                        ForEach(0..<24, id: \.self) { h in
                            Text(String(format: "%02d时", h)).tag(h)
                        }
                    }
                    .frame(width: 72)

                    Picker("", selection: $newEventMinute) {
                        ForEach([0, 15, 30, 45], id: \.self) { m in
                            Text(String(format: "%02d分", m)).tag(m)
                        }
                    }
                    .frame(width: 72)
                }
            }

            if !writable.isEmpty {
                HStack(spacing: 6) {
                    Text("日历：")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Picker("", selection: $newEventCalendarID) {
                        ForEach(writable, id: \.calendarIdentifier) { cal in
                            Text("\(cal.title) (\(cal.source.title))").tag(cal.calendarIdentifier)
                        }
                    }
                    .labelsHidden()
                }
            }

            HStack {
                Spacer()
                Button("取消") { showQuickAdd = false }
                    .controlSize(.small)
                Button("添加") { submitQuickEvent() }
                    .buttonStyle(.borderedProminent)
                    .tint(settings.theme.primaryColor)
                    .controlSize(.small)
                    .disabled(newEventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 268)
    }

    private func submitQuickEvent() {
        let ok = eventService.createEvent(
            title: newEventTitle,
            on: selectedDate,
            isAllDay: newEventAllDay,
            hour: newEventHour,
            minute: newEventMinute,
            calendarID: newEventCalendarID.isEmpty ? nil : newEventCalendarID
        )
        if ok {
            showQuickAdd = false
            newEventTitle = ""
        }
    }

    // MARK: - Month/Year Quick Picker

    private var monthYearPickerPopover: some View {
        VStack(spacing: 10) {
            HStack {
                Button(action: { displayYear -= 1 }) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("\(String(displayYear)) 年")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Button(action: { displayYear += 1 }) {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(1...12, id: \.self) { m in
                    Button(action: {
                        scrollToMonth(year: displayYear, month: m)
                        showMonthPicker = false
                    }) {
                        Text("\(m)月")
                            .font(.system(size: 12, weight: m == displayMonth ? .bold : .regular))
                            .foregroundColor(m == displayMonth ? .white : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(m == displayMonth ? settings.theme.primaryColor : Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 210)
    }

    // MARK: - Navigation & Copy Helpers

    private enum DateCopyFormat {
        case iso, chinese, lunar, full
    }

    private func copyDate(_ info: CalendarDayInfo, format: DateCopyFormat) {
        let text: String
        switch format {
        case .iso:
            text = info.id
        case .chinese:
            text = "\(String(info.year))年\(info.month)月\(info.day)日 \(info.shortWeekdayChinese)"
        case .lunar:
            text = "农历\(info.fullLunarString)"
        case .full:
            text = "\(info.id) \(info.weekdayChinese) \(info.yearGanZhi) 农历\(info.fullLunarString)"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已复制：\(text)")
    }

    private func showToast(_ text: String) {
        toastWorkItem?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            toastMessage = text
        }
        let work = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.2)) {
                toastMessage = nil
            }
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func scrollToMonth(year: Int, month: Int) {
        let clampedYear = max(2016, min(2039, year))
        displayYear = clampedYear
        displayMonth = month
        let wk = engine.firstWeekIndex(year: clampedYear, month: month, weekStartsMonday: settings.weekStartsMonday)
        scrollTargetWeek = min(totalTimelineWeeks - 1, max(0, wk))
    }

    private func shiftYear(by delta: Int) {
        scrollToMonth(year: displayYear + delta, month: displayMonth)
    }

    private func shiftMonth(by delta: Int) {
        var m = displayMonth + delta
        var y = displayYear
        while m > 12 { m -= 12; y += 1 }
        while m < 1 { m += 12; y -= 1 }
        scrollToMonth(year: y, month: m)
    }

    private func moveSelectedDay(by delta: Int) {
        let cal = Calendar(identifier: .gregorian)
        guard let next = cal.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        let ny = cal.component(.year, from: next)
        let nm = cal.component(.month, from: next)
        rangeEndDate = nil
        selectedDate = next
        if ny != displayYear || nm != displayMonth {
            scrollToMonth(year: ny, month: nm)
        }
    }

    private func handleEscape() {
        if rangeEndDate != nil {
            rangeEndDate = nil
        } else if showHolidayOverview {
            showHolidayOverview = false
        } else if showWeatherForecast {
            showWeatherForecast = false
        } else if showMonthPicker {
            showMonthPicker = false
        } else if showQuickAdd {
            showQuickAdd = false
        } else {
            onClosePopover()
        }
    }

    private func jumpToToday() {
        let today = Date()
        let cal = Calendar(identifier: .gregorian)
        let ty = cal.component(.year, from: today)
        let tm = cal.component(.month, from: today)
        rangeEndDate = nil
        selectedDate = today
        scrollToMonth(year: ty, month: tm)
    }

    private func relativeDayText(for info: CalendarDayInfo) -> String {
        let diff = engine.daysDifference(from: Date(), to: info.date)
        if diff == 0 { return "今天" }
        if diff == 1 { return "明天" }
        if diff == -1 { return "昨天" }
        return diff > 0 ? "\(diff) 天后" : "\(-diff) 天前"
    }

    private func highlightTag(for info: CalendarDayInfo) -> String? {
        if info.badge == .rest {
            if let f = info.festival { return "\(f) · 法定休假" }
            return "法定节假日 · 休"
        }
        if info.badge == .work {
            return "调休上班 · 班"
        }
        if let f = info.festival {
            return "节日 · \(f)"
        }
        if let t = info.solarTerm {
            return "节气 · \(t)"
        }
        if let upcoming = engine.nextHighlight(from: info.date), upcoming.daysAway > 0 {
            return "距\(upcoming.name)还有 \(upcoming.daysAway) 天"
        }
        return "查看全年假期"
    }
}

extension Notification.Name {
    static let qingCalendarJumpToToday = Notification.Name("qingCalendarJumpToToday")
}

/// Observes native NSScrollView bounds changes at 120Hz so the active header month updates seamlessly
/// as the user continuously scrolls up and down through weeks (just like macOS Calendar).
private struct ContinuousScrollObserver: NSViewRepresentable {
    let rowPitch: CGFloat
    let onCenterWeekChanged: (Int) -> Void

    func makeNSView(context: Context) -> ScrollObserverNSView {
        let v = ScrollObserverNSView()
        v.rowPitch = rowPitch
        v.onCenterWeekChanged = onCenterWeekChanged
        return v
    }

    func updateNSView(_ nsView: ScrollObserverNSView, context: Context) {
        nsView.rowPitch = rowPitch
        nsView.onCenterWeekChanged = onCenterWeekChanged
    }
}

private final class ScrollObserverNSView: NSView {
    var rowPitch: CGFloat = 47.5
    var onCenterWeekChanged: ((Int) -> Void)?
    private weak var observedClipView: NSClipView?
    private var lastReportedWeek: Int = -1

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detach()
        if window != nil {
            DispatchQueue.main.async { [weak self] in
                self?.attachToEnclosingScrollView()
            }
        }
    }

    deinit {
        detach()
    }

    private func attachToEnclosingScrollView() {
        guard let sv = enclosingScrollView else { return }
        sv.hasVerticalScroller = false
        sv.hasHorizontalScroller = false
        let clip = sv.contentView
        clip.postsBoundsChangedNotifications = true
        observedClipView = clip
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsChanged(_:)),
            name: NSView.boundsDidChangeNotification,
            object: clip
        )
    }

    private func detach() {
        if let clip = observedClipView {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            observedClipView = nil
        }
    }

    @objc private func clipViewBoundsChanged(_ note: Notification) {
        guard let clip = observedClipView,
              let sv = clip.enclosingScrollView,
              let doc = sv.documentView,
              rowPitch > 0 else { return }
        let originY = clip.bounds.origin.y
        let visibleH = clip.bounds.height
        let docH = doc.bounds.height
        let topOffset: CGFloat = doc.isFlipped ? originY : max(0, docH - visibleH - originY)
        // Determine the month represented by the vertical center of the 6 visible rows
        let centerRow = Int(round((topOffset + visibleH * 0.45) / rowPitch))
        if centerRow != lastReportedWeek {
            lastReportedWeek = centerRow
            onCenterWeekChanged?(centerRow)
        }
    }
}

/// Captures keyboard navigation (arrows, ⌘←/⌘→, PageUp/Down, Space, Esc, ⌘C) when not editing text.
/// Scroll wheel & trackpad events pass straight through to the native NSScrollView untouched.
private struct KeyboardNavigationOverlayView: NSViewRepresentable {
    let onStepMonth: (Int) -> Void
    let onMoveDay: (Int) -> Void
    let onJumpToday: () -> Void
    let onEscape: () -> Void
    let onCopySelected: () -> Void

    func makeNSView(context: Context) -> KeyboardNavNSView {
        let view = KeyboardNavNSView()
        view.onStepMonth = onStepMonth
        view.onMoveDay = onMoveDay
        view.onJumpToday = onJumpToday
        view.onEscape = onEscape
        view.onCopySelected = onCopySelected
        return view
    }

    func updateNSView(_ nsView: KeyboardNavNSView, context: Context) {
        nsView.onStepMonth = onStepMonth
        nsView.onMoveDay = onMoveDay
        nsView.onJumpToday = onJumpToday
        nsView.onEscape = onEscape
        nsView.onCopySelected = onCopySelected
    }
}

private final class KeyboardNavNSView: NSView {
    var onStepMonth: ((Int) -> Void)?
    var onMoveDay: ((Int) -> Void)?
    var onJumpToday: (() -> Void)?
    var onEscape: (() -> Void)?
    var onCopySelected: (() -> Void)?

    private var keyMonitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitor()
        } else {
            removeMonitor()
        }
    }

    deinit {
        removeMonitor()
    }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let win = self.window, event.window === win else {
                return event
            }
            if win.firstResponder is NSTextView {
                return event
            }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 123: // Left arrow
            if mods.contains(.command) {
                onStepMonth?(-1)
            } else {
                onMoveDay?(-1)
            }
            return true
        case 124: // Right arrow
            if mods.contains(.command) {
                onStepMonth?(1)
            } else {
                onMoveDay?(1)
            }
            return true
        case 126: // Up arrow
            onMoveDay?(-7)
            return true
        case 125: // Down arrow
            onMoveDay?(7)
            return true
        case 116: // PageUp
            onStepMonth?(-1)
            return true
        case 121: // PageDown
            onStepMonth?(1)
            return true
        case 49: // Space
            if mods.isEmpty {
                onJumpToday?()
                return true
            }
            return false
        case 53: // Escape
            onEscape?()
            return true
        case 8: // C
            if mods == .command {
                onCopySelected?()
                return true
            }
            return false
        default:
            return false
        }
    }
}
