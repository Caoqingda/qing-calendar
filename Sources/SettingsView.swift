import SwiftUI
import EventKit

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var weather = WeatherService.shared
    @ObservedObject var holidaySync = HolidaySyncService.shared
    @ObservedObject var eventService = CalendarEventService.shared
    @ObservedObject var larkService = LarkCalendarService.shared
    @State private var cityDraft: String = AppSettings.shared.weatherCity

    let onQuit: () -> Void

    var body: some View {
        TabView {
            menuBarTab
                .tabItem {
                    Label("状态栏", systemImage: "menubar.rectangle")
                }

            appearanceTab
                .tabItem {
                    Label("外观样式", systemImage: "paintpalette.fill")
                }

            calendarSyncTab
                .tabItem {
                    Label("日程同步", systemImage: "calendar.badge.clock")
                }

            generalTab
                .tabItem {
                    Label("通用与天气", systemImage: "gearshape.fill")
                }
        }
        .padding(16)
        .frame(width: 490, height: 420)
    }

    // MARK: - Tab 1: Status Bar Customization

    private var menuBarTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("顶部菜单栏实时预览")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)

                HStack {
                    Spacer()
                    HStack(spacing: 3) {
                        if settings.showMenuBarIcon {
                            Image(systemName: "calendar")
                                .font(.system(size: 13, weight: .regular))
                        }
                        Text(previewMenuBarTitle())
                            .font(.system(size: 13, weight: .regular))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    Spacer()
                }
            }

            Divider()

            Text("自由勾选顶部菜单栏显示项")
                .font(.system(size: 12.5, weight: .semibold))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                Toggle("显示日历图标", isOn: $settings.showMenuBarIcon)
                Toggle("显示公历日期 (12月3日)", isOn: $settings.showMenuBarDate)
                Toggle("显示星期 (周四)", isOn: $settings.showMenuBarWeekday)
                Toggle("显示实时时间 (14:05)", isOn: $settings.showMenuBarTime)
                Toggle("显示农历 (十月廿五)", isOn: $settings.showMenuBarLunar)
                Toggle("显示实时天气 (8°C)", isOn: $settings.showMenuBarWeather)
            }
            .toggleStyle(.checkbox)

            Divider()

            HStack(spacing: 8) {
                Text("快捷预设：")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                presetButton("替代系统时间") {
                    settings.showMenuBarIcon = false
                    settings.showMenuBarDate = true
                    settings.showMenuBarWeekday = true
                    settings.showMenuBarTime = true
                    settings.showMenuBarLunar = false
                    settings.showMenuBarWeather = false
                }
                presetButton("日期 + 农历") {
                    settings.showMenuBarIcon = false
                    settings.showMenuBarDate = true
                    settings.showMenuBarWeekday = false
                    settings.showMenuBarTime = false
                    settings.showMenuBarLunar = true
                    settings.showMenuBarWeather = false
                }
                presetButton("日期 + 天气") {
                    settings.showMenuBarIcon = false
                    settings.showMenuBarDate = true
                    settings.showMenuBarWeekday = true
                    settings.showMenuBarTime = true
                    settings.showMenuBarLunar = false
                    settings.showMenuBarWeather = true
                }
                presetButton("仅小图标") {
                    settings.showMenuBarIcon = true
                    settings.showMenuBarDate = false
                    settings.showMenuBarWeekday = false
                    settings.showMenuBarTime = false
                    settings.showMenuBarLunar = false
                    settings.showMenuBarWeather = false
                }
            }

            Text("提示：把系统时钟设为「模拟圆钟」后，按住 ⌘ 键将本应用拖到最右侧，即可实现“点击右上角时间直接弹万年历”。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Spacer()
        }
        .padding(.top, 6)
    }

    // MARK: - Tab 2: Theme & Calendar Layout

    private var appearanceTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("选择配色主题（实时生效）")
                .font(.system(size: 12.5, weight: .semibold))

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach(CalendarTheme.allCases) { theme in
                    Button(action: { settings.theme = theme }) {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.sidePanelGradient)
                                .frame(height: 44)
                                .overlay(
                                    HStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(theme.dayBadgeBackground)
                                            .frame(width: 22, height: 22)
                                            .overlay(
                                                Text("3")
                                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                                    .foregroundColor(theme.dayBadgeTextColor)
                                            )
                                        VStack(alignment: .leading, spacing: 2) {
                                            RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.85)).frame(width: 28, height: 4)
                                            RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.55)).frame(width: 20, height: 3)
                                        }
                                    }
                                )
                            Text(theme.displayName)
                                .font(.system(size: 12, weight: settings.theme == theme ? .semibold : .regular))
                                .foregroundColor(settings.theme == theme ? theme.accentTextColor : .primary)
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(settings.theme == theme ? theme.primaryColor.opacity(0.1) : Color.primary.opacity(0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(settings.theme == theme ? theme.primaryColor : Color.primary.opacity(0.08), lineWidth: settings.theme == theme ? 1.8 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                Text("一周开始于：")
                    .font(.system(size: 13))
                Picker("", selection: $settings.weekStartsMonday) {
                    Text("周一").tag(true)
                    Text("周日").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                Spacer()
            }

            Toggle("显示周数（左侧显示 W49 等年度周数）", isOn: $settings.showWeekNumbers)
                .toggleStyle(.checkbox)

            Spacer()
        }
        .padding(.top, 6)
    }

    // MARK: - Tab 3: Calendar Sync (Feishu lark-cli / EventKit / QQ CalDAV / Exchange)

    private var calendarSyncTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Feishu / Lark Read-Only Agenda via local lark-cli
            VStack(alignment: .leading, spacing: 6) {
                Toggle("显示飞书日历日程（只读，通过本机 lark-cli）", isOn: $settings.showLarkEvents)
                    .toggleStyle(.checkbox)

                HStack(spacing: 8) {
                    if let err = larkService.lastError, settings.showLarkEvents {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    } else if larkService.isAvailable {
                        let statusText: String = {
                            if larkService.isSyncing { return "正在同步飞书日程..." }
                            if let synced = larkService.lastSyncedAt {
                                let f = DateFormatter()
                                f.dateFormat = "HH:mm"
                                return "已检测到 lark-cli（最近同步 \(f.string(from: synced))）"
                            }
                            return "已检测到本机 lark-cli，开启即可只读同步"
                        }()
                        Label(statusText, systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.green)
                    } else {
                        Label("未检测到本机 lark-cli（需先安装并登录）", systemImage: "info.circle")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if settings.showLarkEvents {
                        Button(larkService.isSyncing ? "同步中..." : "刷新飞书") {
                            larkService.forceRefresh()
                        }
                        .disabled(larkService.isSyncing)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            Toggle("在日历弹窗中显示系统日程（含已绑定的 QQ / Exchange 日历）", isOn: $settings.showSystemEvents)
                .toggleStyle(.checkbox)

            HStack(spacing: 8) {
                if eventService.isAuthorized {
                    Label("已授权访问 macOS 系统日历", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.green)
                    Spacer()
                    Button("刷新日程") {
                        eventService.reloadCalendarsAndEvents()
                    }
                    .controlSize(.small)
                } else {
                    Label("尚未授权访问系统日历", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.orange)
                    Spacer()
                    Button("立即授权") {
                        eventService.requestAccessIfNeeded()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Button("打开系统日历") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
                }
                .controlSize(.small)
            }

            Divider()

            if eventService.isAuthorized {
                Text("勾选要显示的日历（QQ 日历接入后会自动出现在这里）")
                    .font(.system(size: 12, weight: .semibold))

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(eventService.availableCalendars, id: \.calendarIdentifier) { cal in
                            let isVisible = !settings.hiddenCalendarIDs.contains(cal.calendarIdentifier)
                            Toggle(isOn: Binding(
                                get: { isVisible },
                                set: { show in
                                    var hidden = Set(settings.hiddenCalendarIDs)
                                    if show {
                                        hidden.remove(cal.calendarIdentifier)
                                    } else {
                                        hidden.insert(cal.calendarIdentifier)
                                    }
                                    settings.hiddenCalendarIDs = Array(hidden)
                                    eventService.reloadCalendarsAndEvents()
                                }
                            )) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(nsColor: cal.color ?? .systemBlue))
                                        .frame(width: 8, height: 8)
                                    Text(cal.title)
                                        .font(.system(size: 12.5))
                                    Text("(\(cal.source.title))")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("授权后，只要你在 Mac 自带「日历」里添加 QQ 日历（CalDAV: dav.qq.com）或 Outlook/Exchange，轻万年历就会自动实时同步日程。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(.top, 6)
    }

    // MARK: - Tab 4: General & Weather

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("开机自动启动 轻万年历", isOn: $settings.launchAtLogin)
                .toggleStyle(.checkbox)

            HStack {
                Text("全局呼出快捷键：")
                    .font(.system(size: 13))
                Text("⇧ ⌘ P")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                Text("（↑↓←→ 选日 · ⌘←/→ 切月 · ⌘C 复制 · Esc 关闭）")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Divider()

            Toggle("在右侧卡片显示实时天气", isOn: $settings.weatherEnabled)
                .toggleStyle(.checkbox)
                .onChange(of: settings.weatherEnabled) { _, enabled in
                    if enabled { weather.refresh(cityOverride: settings.weatherCity) }
                }

            HStack(spacing: 8) {
                Text("天气城市：")
                    .font(.system(size: 13))
                TextField("默认：北京（可输入其他城市）", text: $cityDraft)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!settings.weatherEnabled)
                    .onSubmit { saveCityAndRefresh() }
                Button("应用并刷新") {
                    saveCityAndRefresh()
                }
                .disabled(!settings.weatherEnabled)
            }

            if let snap = weather.snapshot {
                Text("当前已同步：\(snap.city) \(snap.tempC)°C \(snap.descriptionChinese)（\(snap.minTempC)°~\(snap.maxTempC)°）")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            Divider()

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("法定节假日自动同步（holiday-cn）")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(holidaySync.statusText)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(holidaySync.isSyncing ? "同步中..." : "立即同步") {
                    holidaySync.syncDefaultYears(force: true)
                }
                .disabled(holidaySync.isSyncing)
                .controlSize(.small)
            }

            Spacer()

            Divider()

            HStack {
                Text("轻万年历 v1.0 · 原生 SwiftUI")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Spacer()
                Button("退出轻万年历", role: .destructive, action: onQuit)
            }
        }
        .padding(.top, 6)
    }

    private func presetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11))
            .controlSize(.small)
    }

    private func saveCityAndRefresh() {
        settings.weatherCity = cityDraft
        weather.refresh(cityOverride: cityDraft)
    }

    private func previewMenuBarTitle() -> String {
        let now = Date()
        let info = ChineseCalendarEngine.shared.dayInfo(for: now)
        var parts: [String] = []
        if settings.showMenuBarDate {
            parts.append("\(info.month)月\(info.day)日")
        }
        if settings.showMenuBarWeekday {
            parts.append(info.shortWeekdayChinese)
        }
        if settings.showMenuBarTime {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            parts.append(f.string(from: now))
        }
        if settings.showMenuBarLunar {
            parts.append(info.fullLunarString)
        }
        if settings.showMenuBarWeather {
            if let snap = weather.snapshot {
                parts.append("\(snap.emoji)\(snap.tempC)°")
            } else {
                parts.append("☀️8°")
            }
        }
        if parts.isEmpty && !settings.showMenuBarIcon {
            return "\(info.month)月\(info.day)日"
        }
        return parts.joined(separator: "\u{200A}")
    }
}
