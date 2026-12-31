import AlfredCore
import CoreLocation
import Foundation
import UIKit

/// Clima de Open-Meteo: gratuito y sin clave para uso personal.
@MainActor
final class WeatherService {
    private let locator = Locator()

    func forecast(city: String?) async throws -> (Forecast, place: String?) {
        if let city {
            let search: CitySearch = try await get(CitySearch.url(for: city))
            guard let match = search.results?.first else {
                throw AssistantError("No encuentro ninguna ciudad llamada \(city).")
            }
            let forecast: Forecast = try await get(Forecast.url(latitude: match.latitude, longitude: match.longitude))
            return (forecast, match.name)
        }
        let here = try await locator.current().coordinate
        return (try await get(Forecast.url(latitude: here.latitude, longitude: here.longitude)), nil)
    }

    private func get<Value: Decodable>(_ url: URL) async throws -> Value {
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw AssistantError("No he podido consultar el clima. Comprueba la conexión e inténtalo de nuevo.")
        }
    }
}

/// Pide la ubicación una sola vez cuando hace falta.
@MainActor
private final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func current() async throws -> CLLocation {
        if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -900 { return recent }
        // En segundo plano, iOS no dice dónde está el dispositivo: vale el último sitio conocido.
        if UIApplication.shared.applicationState == .background, let last = manager.location ?? Self.saved { return last }
        finish(.failure(CancellationError()))
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                requestIfAllowed()
            }
        }
    }

    private nonisolated static let savedKey = "lastPlace"

    private static var saved: CLLocation? {
        guard let place = UserDefaults.standard.array(forKey: savedKey) as? [Double], place.count == 2 else { return nil }
        return CLLocation(latitude: place[0], longitude: place[1])
    }

    private func requestIfAllowed() {
        guard waiting != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default:
            finish(.failure(AssistantError(
                "No tengo permiso para saber dónde estás. Dime la ciudad, por ejemplo: qué tiempo hace en Madrid.")))
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    // CLLocationManager avisa en el hilo donde se creó, que es el principal.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { requestIfAllowed() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        UserDefaults.standard.set([location.coordinate.latitude, location.coordinate.longitude], forKey: Self.savedKey)
        MainActor.assumeIsolated { finish(.success(location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            finish(.failure(AssistantError("No he podido saber dónde estás. Dime la ciudad y te cuento el clima.")))
        }
    }
}
