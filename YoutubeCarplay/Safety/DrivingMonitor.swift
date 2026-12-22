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
    private var lastLocation: CLLocation?
    private var stopTimer: Task<Void, Never>?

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

    /// Simulator only (phone UI ▸ ⋯ menu): ignore driving detection while testing.
    /// Not available on a real iPhone, where the safety check always applies.
    static let ignoreDrivingKey = "debug.ignoreDriving"
    static var ignoreDriving: Bool {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.bool(forKey: ignoreDrivingKey)
        #else
        return false
        #endif
    }

    /// Re-evaluates after the debug switch changes.
    func refresh() {
        if Self.ignoreDriving { setMoving(false) }
    }

    private func process(_ location: CLLocation) {
        // CLLocation.speed is -1 when Core Location has no speed (e.g. standing still, or a fixed
        // simulated location): estimate it from the distance to the previous fix instead.
        var speed = location.speed
        if speed < 0 {
            if let last = lastLocation {
                let seconds = location.timestamp.timeIntervalSince(last.timestamp)
                speed = seconds > 0 ? location.distance(from: last) / seconds : 0
                // > 250 km/h means the position jumped (GPS fix, simulated location change): ignore.
                if speed > 70 { speed = 0 }
            } else {
                speed = 0
            }
        }
        lastLocation = location

        if Self.ignoreDriving {
            setMoving(false)
        } else if speed >= movingSpeed {
            stopTimer?.cancel()
            stopTimer = nil
            setMoving(true)
        } else if speed <= stoppedSpeed, isMoving, stopTimer == nil {
            // Parked once the car has stayed slow for `stopDelay` seconds. A timer is used because a
            // stationary phone may not send any further location updates.
            stopTimer = Task { [stopDelay] in
                try? await Task.sleep(for: .seconds(stopDelay))
                guard !Task.isCancelled else { return }
                self.stopTimer = nil
                self.setMoving(false)
            }
        }
    }

    private func setMoving(_ moving: Bool) {
        guard moving != isMoving else { return }
        isMoving = moving
        if moving, PlayerController.shared.isPlaying {
            PlayerController.shared.pause()
            PlayerController.shared.lastError = Self.blockedMessage
        }
    }
}

extension DrivingMonitor: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in self.process(location) }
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
