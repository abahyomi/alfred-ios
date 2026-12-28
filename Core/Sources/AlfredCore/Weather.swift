import Foundation

/// Respuesta de https://api.open-meteo.com/v1/forecast
public struct Forecast: Decodable, Sendable {
    public struct Current: Decodable, Sendable {
        public let temperature: Double
        public let code: Int
        enum CodingKeys: String, CodingKey { case temperature = "temperature_2m", code = "weather_code" }
    }

    public struct Daily: Decodable, Sendable {
        public let codes: [Int]
        public let highs: [Double]
        public let lows: [Double]
        /// Open-Meteo devuelve null cuando no tiene el dato.
        public let rainChances: [Int?]
        enum CodingKeys: String, CodingKey {
            case codes = "weather_code"
            case highs = "temperature_2m_max"
            case lows = "temperature_2m_min"
            case rainChances = "precipitation_probability_max"
        }
    }

    public let current: Current
    public let daily: Daily

    public static func url(latitude: Double, longitude: Double) -> URL {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        parts.queryItems = [
            // Dos decimales (alrededor de 1 km) bastan y no revelan la posición exacta.
            .init(name: "latitude", value: String(format: "%.2f", latitude)),
            .init(name: "longitude", value: String(format: "%.2f", longitude)),
            .init(name: "current", value: "temperature_2m,weather_code"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "7"),
        ]
        return parts.url!
    }

    /// Código WMO en palabras.
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: "cielo despejado"
        case 1, 2: "algunas nubes"
        case 3: "cielo cubierto"
        case 45, 48: "niebla"
        case 51...57: "llovizna"
        case 61...67: "lluvia"
        case 71...77, 85, 86: "nieve"
        case 80...82: "chubascos"
        case 95...99: "tormenta"
        default: "tiempo variable"
        }
    }
}

/// Respuesta de https://geocoding-api.open-meteo.com/v1/search
public struct CitySearch: Decodable, Sendable {
    public struct City: Decodable, Sendable {
        public let name: String
        public let latitude: Double
        public let longitude: Double
    }

    /// No aparece cuando no hay coincidencias.
    public let results: [City]?

    public static func url(for city: String) -> URL {
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        parts.queryItems = [
            .init(name: "name", value: city),
            .init(name: "count", value: "1"),
            .init(name: "language", value: "es"),
        ]
        return parts.url!
    }
}
