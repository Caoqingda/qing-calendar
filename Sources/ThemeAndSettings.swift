import SwiftUI
import Combine

enum CalendarTheme: String, CaseIterable, Identifiable {
    case ocean     // 雅致海蓝
    case mint      // 小清新青绿
    case sunset    // 落日暖橙
    case sakura    // 温馨樱粉

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ocean:    return "雅致海蓝"
        case .mint:     return "小清新青"
        case .sunset:   return "落日暖橙"
        case .sakura:   return "樱花粉黛"
        }
    }

    var primaryColor: Color {
        switch self {
        case .ocean:    return Color(hex: 0x2474E5)
        case .mint:     return Color(hex: 0x16A085)
        case .sunset:   return Color(hex: 0xF07B1E)
        case .sakura:   return Color(hex: 0xE66494)
        }
    }

    var secondaryColor: Color {
        switch self {
        case .ocean:    return Color(hex: 0x1B47A8)
        case .mint:     return Color(hex: 0x0E7278)
        case .sunset:   return Color(hex: 0xDF4819)
        case .sakura:   return Color(hex: 0xB84074)
        }
    }

    var headerGradient: LinearGradient {
        LinearGradient(
            colors: [primaryColor, primaryColor.opacity(0.92)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var sidePanelGradient: LinearGradient {
        LinearGradient(
            colors: [primaryColor, secondaryColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var dayBadgeBackground: Color {
        switch self {
        case .ocean:    return Color(hex: 0xF7B731)
        case .mint:     return Color(hex: 0x5BE5C0)
        case .sunset:   return Color(hex: 0xFFD046)
        case .sakura:   return Color(hex: 0xFFB8D1)
        }
    }

    var dayBadgeTextColor: Color {
        switch self {
        case .sunset, .mint, .sakura:
            return Color(hex: 0x2B1B12)
        default:
            return .white
        }
    }

    var accentTextColor: Color {
        return primaryColor
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    @Published var theme: CalendarTheme {
        didSet { defaults.set(theme.rawValue, forKey: "theme") }
    }
    @Published var weekStartsMonday: Bool {
        didSet { defaults.set(weekStartsMonday, forKey: "weekStartsMonday") }
    }
    @Published var showWeekNumbers: Bool {
        didSet { defaults.set(showWeekNumbers, forKey: "showWeekNumbers") }
    }
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") }
    }
    @Published var showMenuBarDate: Bool {
        didSet { defaults.set(showMenuBarDate, forKey: "showMenuBarDate") }
    }
    @Published var showMenuBarWeekday: Bool {
        didSet { defaults.set(showMenuBarWeekday, forKey: "showMenuBarWeekday") }
    }
    @Published var showMenuBarTime: Bool {
        didSet { defaults.set(showMenuBarTime, forKey: "showMenuBarTime") }
    }
    @Published var showMenuBarLunar: Bool {
        didSet { defaults.set(showMenuBarLunar, forKey: "showMenuBarLunar") }
    }
    @Published var showMenuBarWeather: Bool {
        didSet { defaults.set(showMenuBarWeather, forKey: "showMenuBarWeather") }
    }
    @Published var weatherEnabled: Bool {
        didSet { defaults.set(weatherEnabled, forKey: "weatherEnabled") }
    }
    @Published var weatherCity: String {
        didSet { defaults.set(weatherCity, forKey: "weatherCity") }
    }
    @Published var pinPopover: Bool {
        didSet { defaults.set(pinPopover, forKey: "pinPopover") }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            Self.applyLaunchAtLogin(enabled: launchAtLogin)
        }
    }
    @Published var showSystemEvents: Bool {
        didSet { defaults.set(showSystemEvents, forKey: "showSystemEvents") }
    }
    @Published var showLarkEvents: Bool {
        didSet { defaults.set(showLarkEvents, forKey: "showLarkEvents") }
    }
    @Published var hiddenCalendarIDs: [String] {
        didSet { defaults.set(hiddenCalendarIDs, forKey: "hiddenCalendarIDs") }
    }
    @Published var defaultEventCalendarID: String {
        didSet { defaults.set(defaultEventCalendarID, forKey: "defaultEventCalendarID") }
    }

    var hasAgendaStrip: Bool {
        showSystemEvents || showLarkEvents
    }

    private init() {
        let rawTheme = defaults.string(forKey: "theme") ?? CalendarTheme.ocean.rawValue
        self.theme = CalendarTheme(rawValue: rawTheme) ?? .ocean
        self.weekStartsMonday = defaults.object(forKey: "weekStartsMonday") as? Bool ?? true
        self.showWeekNumbers = defaults.object(forKey: "showWeekNumbers") as? Bool ?? false
        // Default menu bar style: "12月3日 周四 14:05" — looks native right next to clock, zero extra clutter
        self.showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? false
        self.showMenuBarDate = defaults.object(forKey: "showMenuBarDate") as? Bool ?? true
        self.showMenuBarWeekday = defaults.object(forKey: "showMenuBarWeekday") as? Bool ?? true
        self.showMenuBarTime = defaults.object(forKey: "showMenuBarTime") as? Bool ?? true
        self.showMenuBarLunar = defaults.object(forKey: "showMenuBarLunar") as? Bool ?? false
        self.showMenuBarWeather = defaults.object(forKey: "showMenuBarWeather") as? Bool ?? false
        self.weatherEnabled = defaults.object(forKey: "weatherEnabled") as? Bool ?? true
        let savedCity = defaults.string(forKey: "weatherCity")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.weatherCity = savedCity.isEmpty ? "北京" : savedCity
        self.pinPopover = defaults.object(forKey: "pinPopover") as? Bool ?? false
        if defaults.object(forKey: "launchAtLogin") == nil {
            Self.applyLaunchAtLogin(enabled: true)
            defaults.set(true, forKey: "launchAtLogin")
            self.launchAtLogin = true
        } else {
            self.launchAtLogin = Self.isLaunchAgentInstalled()
        }
        self.showSystemEvents = defaults.object(forKey: "showSystemEvents") as? Bool ?? true
        self.showLarkEvents = defaults.object(forKey: "showLarkEvents") as? Bool ?? false
        self.hiddenCalendarIDs = defaults.stringArray(forKey: "hiddenCalendarIDs") ?? []
        self.defaultEventCalendarID = defaults.string(forKey: "defaultEventCalendarID") ?? ""
    }

    static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.qingda.qingcalendar.plist")
    }

    static func isLaunchAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    static func applyLaunchAtLogin(enabled: Bool) {
        let fm = FileManager.default
        let url = launchAgentURL
        if enabled {
            let appExec = "/Applications/轻万年历.app/Contents/MacOS/QingCalendar"
            let execPath = fm.fileExists(atPath: appExec) ? appExec : (Bundle.main.executablePath ?? appExec)
            let plist: [String: Any] = [
                "Label": "com.qingda.qingcalendar",
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: url)
            }
        } else {
            try? fm.removeItem(at: url)
        }
    }
}
