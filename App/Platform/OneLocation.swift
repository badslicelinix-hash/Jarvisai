#if os(iOS)
import CoreLocation
import Foundation
import SwiftUI

@MainActor final class OneLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var map: URL?
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
    }

    func request() {
        clear()
        busy = true
        status = "Consultando o iPhone…"
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { readOnce() }
    }

    private func readOnce() {
        guard busy else { return }
        guard [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) else {
            clear(); status = AssistantError.devicePermission.message; return
        }
        manager.requestLocation()
        timeout?.cancel()
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled { self?.clear(); self?.status = "Sem posição recente. Tente em outro local." }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, self.manager.authorizationStatus != .notDetermined else { return }
            if self.busy { self.readOnce() }
            else if ![.authorizedAlways, .authorizedWhenInUse].contains(self.manager.authorizationStatus) { self.clear() }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard self?.busy == true else { return }
            self?.clear(); self?.status = "Não foi possível obter uma posição recente."
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let value = locations.last, value.horizontalAccuracy >= 0,
              abs(value.timestamp.timeIntervalSinceNow) < 180, CLLocationCoordinate2DIsValid(value.coordinate) else { return }
        let point = String(format: "%.2f,%.2f", locale: Locale(identifier: "en_US_POSIX"),
                           value.coordinate.latitude, value.coordinate.longitude)
        let accuracy = Int(value.horizontalAccuracy.rounded())
        Task { @MainActor [weak self] in
            guard let self, self.busy else { return }
            self.clear()
            self.status = "Coordenadas aproximadas · \(point)\nMargem informada pelo iOS · \(accuracy) m"
            self.map = URL(string: "https://maps.apple.com/?ll=" + point)
        }
    }
    func clear() {
        timeout?.cancel()
        timeout = nil
        manager.stopUpdatingLocation()
        busy = false
        map = nil
        status = ""
    }
}
#endif
