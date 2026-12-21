import Combine
import CoreLocation

/// Safety gate: video is only allowed while the vehicle is (approximately) stationary.
///
/// CarPlay itself does not give third-party apps the vehicle speed or gear. Cars that support
/// Apple's "video in car" feature stop the video on the head unit when driving, but we also
/// pause on our side using the iPhone's GPS speed, so the app never shows video while moving.
@MainActor
final class DrivingMonitor: NSObject, ObservableObject {
    static let shared = DrivingMonitor()
    static let blockedMessage = "Xe đang di chuyển – video bị tắt vì an toàn. Hãy dừng xe để xem."

    /// > ~10 km/h counts as driving; < ~3.6 km/h for `stopDelay` seconds counts as parked.
    private let movingSpeed: CLLocationSpeed = 2.8
    private let stoppedSpeed: CLLocationSpeed = 1.0
    private let stopDelay: TimeInterval = 5

    @Published private(set) var isMoving = false
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    /// Without location permission we cannot know — allow, but the head unit still enforces its own rule.
    var allowsVideo: Bool { !isMoving }

    private let manager = CLLocationManager()
    private var slowSince: Date?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        // Needs "location" in UIBackgroundModes (see project.yml), otherwise this line crashes.
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
    }

    func start() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    private func process(speed: CLLocationSpeed) {
        guard speed >= 0 else { return }   // -1 = invalid reading
        if speed >= movingSpeed {
            slowSince = nil
            if !isMoving {
                isMoving = true
                if PlayerController.shared.isPlaying {
                    PlayerController.shared.pause()
                    PlayerController.shared.lastError = Self.blockedMessage
                }
            }
        } else if speed <= stoppedSpeed {
            let since = slowSince ?? Date()
            slowSince = since
            if isMoving, Date().timeIntervalSince(since) >= stopDelay {
                isMoving = false
            }
        }
    }
}

extension DrivingMonitor: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let speed = locations.last?.speed else { return }
        Task { @MainActor in self.process(speed: speed) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("[DrivingMonitor] location error: \(error)")
    }
}
