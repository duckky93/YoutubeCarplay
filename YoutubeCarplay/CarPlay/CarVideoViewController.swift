import Combine
import UIKit

/// Root view controller of the CarPlay window (window mode only). PlayerController moves the
/// shared WKWebView into `view`, so the YouTube player fills the car screen.
final class CarVideoViewController: UIViewController {
    private let idleLabel = UILabel()
    private let drivingOverlay = UIView()
    private var cancellables = Set<AnyCancellable>()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        idleLabel.text = "Chọn ‹ Danh sách › để chọn video"
        idleLabel.textColor = .lightGray
        idleLabel.font = .preferredFont(forTextStyle: .title3)
        idleLabel.textAlignment = .center
        idleLabel.numberOfLines = 0

        let icon = UIImageView(image: UIImage(systemName: "car.side.fill"))
        icon.tintColor = .white
        icon.contentMode = .scaleAspectFit
        let message = UILabel()
        message.text = DrivingMonitor.blockedMessage
        message.textColor = .white
        message.font = .preferredFont(forTextStyle: .title2)
        message.textAlignment = .center
        message.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [icon, message])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center

        drivingOverlay.backgroundColor = .black
        drivingOverlay.isHidden = true

        for v in [idleLabel, drivingOverlay, stack] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(idleLabel)
        view.addSubview(drivingOverlay)
        drivingOverlay.addSubview(stack)
        NSLayoutConstraint.activate([
            idleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            idleLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            idleLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),
            drivingOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            drivingOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            drivingOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drivingOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: drivingOverlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: drivingOverlay.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: drivingOverlay.widthAnchor, multiplier: 0.8),
            icon.heightAnchor.constraint(equalToConstant: 56),
        ])

        // Safety: never show video on the car screen while the car is moving.
        DrivingMonitor.shared.$isMoving
            .receive(on: RunLoop.main)
            .sink { [weak self] moving in
                guard let self else { return }
                self.drivingOverlay.isHidden = !moving
                self.view.bringSubviewToFront(self.drivingOverlay)
            }
            .store(in: &cancellables)

        PlayerController.shared.$currentVideo
            .map { $0 == nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] idle in self?.idleLabel.isHidden = !idle }
            .store(in: &cancellables)
    }
}
