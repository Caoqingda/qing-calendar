import Foundation
import Combine

struct DailyForecastItem: Codable, Identifiable {
    let dateKey: String   // yyyy-MM-dd
    let minTempC: Int
    let maxTempC: Int
    let weatherCode: Int

    var id: String { dateKey }

    var descriptionChinese: String { WeatherSnapshot.describe(code: weatherCode) }
    var sfSymbol: String { WeatherSnapshot.symbol(code: weatherCode) }

    var shortDateLabel: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        guard let d = df.date(from: dateKey) else { return dateKey }
        let cal = Calendar(identifier: .gregorian)
        if cal.isDateInToday(d) { return "今天" }
        if cal.isDateInTomorrow(d) { return "明天" }
        let out = DateFormatter()
        out.locale = Locale(identifier: "zh_CN")
        out.dateFormat = "M/d EEE"
        return out.string(from: d)
    }
}

struct WeatherSnapshot: Codable {
    let city: String
    let tempC: Int
    let minTempC: Int
    let maxTempC: Int
    let weatherCode: Int
    let dailyForecast: [DailyForecastItem]?
    let updatedAt: Date

    var descriptionChinese: String { Self.describe(code: weatherCode) }
    var sfSymbol: String { Self.symbol(code: weatherCode) }

    static func describe(code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1, 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 61, 63, 65: return "雨"
        case 66, 67: return "冻雨"
        case 71, 73, 75, 77: return "雪"
        case 80, 81, 82: return "阵雨"
        case 85, 86: return "阵雪"
        case 95, 96, 99: return "雷阵雨"
        default: return "多云"
        }
    }

    static func symbol(code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 61, 63, 65, 80, 81, 82: return "cloud.rain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.sun.fill"
        }
    }

    var emoji: String {
        switch weatherCode {
        case 0: return "☀️"
        case 1, 2: return "⛅"
        case 3: return "☁️"
        case 45, 48: return "🌫️"
        case 51, 53, 55, 61, 63, 65, 80, 81, 82: return "🌧️"
        case 71, 73, 75, 77, 85, 86: return "❄️"
        case 95, 96, 99: return "⛈️"
        default: return "🌤️"
        }
    }
}

final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    @Published var snapshot: WeatherSnapshot?
    @Published var isLoading = false

    private let cacheKey = "cachedWeatherSnapshot"
    private var timer: Timer?

    private init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(WeatherSnapshot.self, from: data) {
            self.snapshot = cached
        }
        startPeriodicRefresh()
    }

    func startPeriodicRefresh() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            self?.refreshIfEnabled()
        }
        refreshIfEnabled()
    }

    func refreshIfEnabled() {
        guard AppSettings.shared.weatherEnabled else { return }
        refresh(cityOverride: AppSettings.shared.weatherCity)
    }

    func refresh(cityOverride: String) {
        guard !isLoading else { return }
        isLoading = true
        let trimmed = cityOverride.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            let result = await fetchWeather(cityQuery: trimmed)
            await MainActor.run {
                self.isLoading = false
                if let result {
                    self.snapshot = result
                    if let data = try? JSONEncoder().encode(result) {
                        UserDefaults.standard.set(data, forKey: self.cacheKey)
                    }
                }
            }
        }
    }

    private func fetchWeather(cityQuery: String) async -> WeatherSnapshot? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)

        var lat: Double = 39.9042
        var lon: Double = 116.4074
        var cityName = "北京"

        if !cityQuery.isEmpty && cityQuery != "北京" {
            // Geocode custom city via Open-Meteo
            if let encoded = cityQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=zh&format=json"),
               let (data, _) = try? await session.data(from: url),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = json["results"] as? [[String: Any]],
               let first = results.first,
               let fLat = first["latitude"] as? Double,
               let fLon = first["longitude"] as? Double {
                lat = fLat
                lon = fLon
                cityName = (first["name"] as? String) ?? cityQuery
            }
        }

        let finalLat = lat
        let finalLon = lon

        let forecastURLStr = "https://api.open-meteo.com/v1/forecast?latitude=\(finalLat)&longitude=\(finalLon)&current=temperature_2m,weather_code&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=6"
        guard let url = URL(string: forecastURLStr),
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["current"] as? [String: Any],
              let temp = current["temperature_2m"] as? Double,
              let code = current["weather_code"] as? Int else {
            return nil
        }

        var minT = Int(temp.rounded()) - 3
        var maxT = Int(temp.rounded()) + 3
        var forecastItems: [DailyForecastItem] = []

        if let daily = json["daily"] as? [String: Any],
           let times = daily["time"] as? [String],
           let mins = daily["temperature_2m_min"] as? [Double],
           let maxs = daily["temperature_2m_max"] as? [Double],
           let codes = daily["weather_code"] as? [Int] {
            if let lo = mins.first, let hi = maxs.first {
                minT = Int(lo.rounded())
                maxT = Int(hi.rounded())
            }
            let count = min(times.count, min(mins.count, min(maxs.count, codes.count)))
            for i in 0..<count {
                forecastItems.append(DailyForecastItem(
                    dateKey: times[i],
                    minTempC: Int(mins[i].rounded()),
                    maxTempC: Int(maxs[i].rounded()),
                    weatherCode: codes[i]
                ))
            }
        }

        return WeatherSnapshot(
            city: cityName,
            tempC: Int(temp.rounded()),
            minTempC: minT,
            maxTempC: maxT,
            weatherCode: code,
            dailyForecast: forecastItems,
            updatedAt: Date()
        )
    }

    private static func localizedCityName(_ raw: String) -> String {
        let map: [String: String] = [
            "Beijing": "北京", "Shanghai": "上海", "Shenzhen": "深圳",
            "Guangzhou": "广州", "Hangzhou": "杭州", "Chengdu": "成都",
            "Nanjing": "南京", "Wuhan": "武汉", "Xian": "西安", "Xi'an": "西安",
            "Chongqing": "重庆", "Suzhou": "苏州", "Tianjin": "天津",
            "Hong Kong": "香港", "Singapore": "新加坡", "Tokyo": "东京"
        ]
        return map[raw] ?? raw
    }
}
