import CoreLocation
import Foundation
import MiHealthCore

/// 一次性粗略位置请求（SET-04）。仅在用户主动开启「户外跑步温湿度补偿」时调用；
/// 不在启动时请求，也不连续追踪位置。
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    enum ProviderError: Error {
        case unsupported
        case denied
        case failed
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var didRequestAuthorization = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 请求一次粗略位置，返回四舍五入到 0.1° 的经纬度与当前时区偏移。
    func requestCoarseLocation() async throws -> CoarseWeatherLocation {
        if !CLLocationManager.locationServicesEnabled() {
            throw ProviderError.unsupported
        }
        let status = manager.authorizationStatus
        switch status {
        case .denied, .restricted:
            throw ProviderError.denied
        case .notDetermined:
            didRequestAuthorization = true
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        let location: CLLocation = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CLLocation, Error>) in
            self.continuation = cont
            self.timeoutTask?.cancel()
            self.timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { return }
                self?.finish(.failure(ProviderError.failed))
            }
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                manager.requestLocation()
            }
        }
        timeoutTask?.cancel()
        timeoutTask = nil
        let tzOffsetMin = TimeZone.current.secondsFromGMT() / 60
        return CoarseWeatherLocation(
            lat: roundCoarseCoord(location.coordinate.latitude),
            lon: roundCoarseCoord(location.coordinate.longitude),
            tzOffsetMin: Double(tzOffsetMin)
        )
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        manager.stopUpdatingLocation()
        switch result {
        case .success(let loc): cont.resume(returning: loc)
        case .failure(let err): cont.resume(throwing: err)
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, self.continuation != nil, self.didRequestAuthorization else { return }
            switch self.manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                self.didRequestAuthorization = false
                self.manager.requestLocation()
            case .denied, .restricted:
                self.didRequestAuthorization = false
                self.finish(.failure(ProviderError.denied))
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let loc = locations.last
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let loc {
                self.finish(.success(loc))
            } else {
                self.finish(.failure(ProviderError.failed))
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let isDenied = (error as? CLError)?.code == .denied
        Task { @MainActor [weak self] in
            guard let self else { return }
            if isDenied {
                self.finish(.failure(ProviderError.denied))
            } else {
                self.finish(.failure(ProviderError.failed))
            }
        }
    }
}
