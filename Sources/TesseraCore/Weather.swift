import Foundation

/// Today's weather from open-meteo.com, which needs no account.
public struct Weather: Equatable, Sendable {
    public var temperature: Double, feelsLike: Double, high: Double, low: Double
    public var code: Int
    public var isDay: Bool
    public struct Day: Equatable, Sendable { public var date: Date, code: Int, high: Double, low: Double }
    /// Today and the days after it.
    public var days: [Day] = []
    public var humidity: Double?, wind: Double?

    public struct Place: Equatable, Sendable { public var name: String, latitude: Double, longitude: Double
        /// Region and country, to tell places with the same name apart.
        public var detail = ""
        public init(name: String, latitude: Double, longitude: Double, detail: String = "") { self.name = name; self.latitude = latitude; self.longitude = longitude; self.detail = detail }

        /// How it's kept in the config file.
        public var saved: String { String(format: "%.1f, %.1f, ", latitude, longitude) + name }
        public init?(saved: String) {
            let p = saved.split(separator: ",", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 3, let a = Double(p[0]), let b = Double(p[1]), abs(a) <= 90, abs(b) <= 180 else { return nil }
            self.init(name: p[2], latitude: a, longitude: b)
        }
    }

    /// The biggest city of the Mac's time zone, as a first guess that needs no permission. "Asia/Riyadh" is Riyadh.
    public static func guess(_ zone: String = TimeZone.current.identifier) -> String? {
        let p = zone.split(separator: "/")
        guard p.count > 1, p[0] != "Etc", let last = p.last else { return nil }
        return last.replacingOccurrences(of: "_", with: " ")
    }

    public static func placeURL(_ city: String, language: String = "en") -> URL? {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        c?.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "6"), URLQueryItem(name: "language", value: language)]
        return c?.url
    }

    /// The place is rounded to about 10 km: enough for weather, and nobody needs to know more.
    public static func url(_ p: Place, fahrenheit: Bool) -> URL? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        func short(_ v: Double) -> String { String(format: "%.1f", v) }
        c?.queryItems = [
            URLQueryItem(name: "latitude", value: short(p.latitude)), URLQueryItem(name: "longitude", value: short(p.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
            URLQueryItem(name: "forecast_days", value: "7"), URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        return c?.url
    }

    public static func place(from data: Data) -> Place? { places(from: data).first }
    public static func places(from data: Data) -> [Place] {
        struct Reply: Decodable { struct Hit: Decodable { var name: String, latitude: Double, longitude: Double; var admin1: String?, country: String? }; var results: [Hit]? }
        return ((try? JSONDecoder().decode(Reply.self, from: data))?.results ?? []).map { h in
            Place(name: h.name, latitude: h.latitude, longitude: h.longitude, detail: [h.admin1, h.country].compactMap { $0 }.filter { $0 != h.name && !$0.isEmpty }.joined(separator: ", "))
        }
    }

    public init?(data: Data) {
        struct Reply: Decodable {
            struct Now: Decodable { var temperature_2m: Double, apparent_temperature: Double, weather_code: Int, is_day: Int; var relative_humidity_2m: Double?, wind_speed_10m: Double? }
            struct Daily: Decodable { var temperature_2m_max: [Double], temperature_2m_min: [Double]; var time: [String]?, weather_code: [Int]? }
            var current: Now, daily: Daily
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: data), let high = r.daily.temperature_2m_max.first, let low = r.daily.temperature_2m_min.first else { return nil }
        temperature = r.current.temperature_2m; feelsLike = r.current.apparent_temperature
        self.high = high; self.low = low; code = r.current.weather_code; isDay = r.current.is_day == 1
        humidity = r.current.relative_humidity_2m; wind = r.current.wind_speed_10m
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.dateFormat = "yyyy-MM-dd"
        for (i, t) in (r.daily.time ?? []).enumerated() {
            guard let date = read.date(from: t), i < r.daily.temperature_2m_max.count, i < r.daily.temperature_2m_min.count, let c = r.daily.weather_code, i < c.count else { break }
            days.append(Day(date: date, code: c[i], high: r.daily.temperature_2m_max[i], low: r.daily.temperature_2m_min[i]))
        }
    }

    /// The weather in words, with its SF Symbol. Codes are the WMO's.
    public var summary: (name: String, symbol: String) { Self.summary(code, isDay: isDay) }
    public static func summary(_ code: Int, isDay: Bool = true) -> (name: String, symbol: String) {
        switch code {
        case 0: return ("Clear", isDay ? "sun.max" : "moon.stars")
        case 1, 2: return ("Partly cloudy", isDay ? "cloud.sun" : "cloud.moon")
        case 3: return ("Cloudy", "cloud")
        case 45, 48: return ("Fog", "cloud.fog")
        case 51...57: return ("Drizzle", "cloud.drizzle")
        case 61...67, 80...82: return ("Rain", "cloud.rain")
        case 71...77, 85, 86: return ("Snow", "cloud.snow")
        case 95...99: return ("Thunderstorm", "cloud.bolt.rain")
        default: return ("Weather", "cloud")
        }
    }
}
