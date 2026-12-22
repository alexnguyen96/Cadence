import CoreLocation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let places = LocationReminders()
  private let shield = PrivacyShield()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets reminders show while the app is open, and taps reach the app.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    places.attach(to: engineBridge.applicationRegistrar.messenger())
    shield.attach(to: engineBridge.applicationRegistrar.messenger())
  }
}

/// Hides the app in the app switcher and keeps its data out of backups.
/// The Dart side is `lib/services/app_lock.dart`.
final class PrivacyShield: NSObject {
  private var isOn = false
  private var cover: UIView?
  private var channel: FlutterMethodChannel?

  func attach(to messenger: FlutterBinaryMessenger) {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(hide),
      name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(
      self, selector: #selector(show),
      name: UIApplication.didBecomeActiveNotification, object: nil)
    let channel = FlutterMethodChannel(name: "cadence/privacy", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      let on = call.arguments as? Bool ?? false
      switch call.method {
      case "cover":
        self?.isOn = on
        result(nil)
      case "skipBackup":
        do {
          try Self.skipBackup(on)
          result(nil)
        } catch {
          result(FlutterError(code: "backup", message: error.localizedDescription, details: nil))
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  @objc private func hide() {
    guard isOn, cover == nil else { return }
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    guard let window else { return }
    let view = UIView(frame: window.bounds)
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.backgroundColor = .systemBackground
    window.addSubview(view)
    cover = view
  }

  @objc private func show() {
    cover?.removeFromSuperview()
    cover = nil
  }

  /// A folder left out of backups takes everything inside it along.
  private static func skipBackup(_ skip: Bool) throws {
    var folder = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = skip
    try folder.setResourceValues(values)
  }
}

/// Reminders that fire on arriving at or leaving a place, plus place search.
/// The Dart side is `lib/services/notifier.dart`.
final class LocationReminders: NSObject, CLLocationManagerDelegate {
  private static let prefix = "place."
  private let manager = CLLocationManager()
  private let geocoder = CLGeocoder()
  private var channel: FlutterMethodChannel?
  private var waiting: [FlutterResult] = []

  func attach(to messenger: FlutterBinaryMessenger) {
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    let channel = FlutterMethodChannel(name: "cadence/location", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "set": self?.set(call.arguments as? [[String: Any]] ?? [], result)
      case "find": self?.find(call.arguments as? String ?? "", result)
      case "here": self?.here(result)
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  // MARK: Reminders

  private func set(_ reminders: [[String: Any]], _ result: @escaping FlutterResult) {
    if !reminders.isEmpty, manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    }
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { pending in
      center.removePendingNotificationRequests(
        withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
      for (index, reminder) in reminders.enumerated() {
        if let request = Self.request(for: reminder, number: index) {
          center.add(request)
        }
      }
      DispatchQueue.main.async { result(nil) }
    }
  }

  private static func request(
    for reminder: [String: Any], number: Int
  ) -> UNNotificationRequest? {
    guard let id = reminder["id"] as? String,
      let task = reminder["task"] as? String,
      let latitude = (reminder["latitude"] as? NSNumber)?.doubleValue,
      let longitude = (reminder["longitude"] as? NSNumber)?.doubleValue
    else { return nil }
    let middle = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard CLLocationCoordinate2DIsValid(middle) else { return nil }

    // iOS does not notice regions smaller than about 100 m reliably.
    let radius = min(max((reminder["radius"] as? NSNumber)?.doubleValue ?? 100, 100), 5000)
    let region = CLCircularRegion(center: middle, radius: radius, identifier: prefix + id)
    let enter = (reminder["enter"] as? NSNumber)?.boolValue ?? true
    region.notifyOnEntry = enter
    region.notifyOnExit = !enter

    let content = UNMutableNotificationContent()
    content.title = reminder["title"] as? String ?? ""
    content.body = reminder["body"] as? String ?? ""
    content.sound = .default
    // The same keys flutter_local_notifications writes, so that it reports a
    // tap on these reminders like any other.
    content.userInfo = [
      "NotificationId": 900_000 + number,
      "presentAlert": true,
      "presentSound": true,
      "presentBadge": false,
      "presentBanner": true,
      "presentList": true,
      "payload": "task:" + task,
    ]
    return UNNotificationRequest(
      identifier: prefix + id,
      content: content,
      trigger: UNLocationNotificationTrigger(region: region, repeats: true))
  }

  // MARK: Places

  private func find(_ query: String, _ result: @escaping FlutterResult) {
    geocoder.cancelGeocode()
    geocoder.geocodeAddressString(query) { marks, error in
      if let error = error as? CLError, error.code == .network {
        result(FlutterError(code: "offline", message: "Place search needs a connection.", details: nil))
        return
      }
      result((marks ?? []).compactMap { Self.describe($0) })
    }
  }

  private func here(_ result: @escaping FlutterResult) {
    waiting.append(result)
    switch manager.authorizationStatus {
    case .notDetermined: manager.requestWhenInUseAuthorization()
    case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
    default: refuse()
    }
  }

  private func refuse() {
    finish(
      FlutterError(
        code: "denied",
        message: "Allow location for Cadence in iOS Settings, Privacy, Location Services.",
        details: nil))
  }

  private func finish(_ value: Any?) {
    let results = waiting
    waiting = []
    results.forEach { $0(value) }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    // Also called once when the manager is created, when nobody is waiting.
    guard !waiting.isEmpty else { return }
    switch manager.authorizationStatus {
    case .notDetermined: break
    case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
    default: refuse()
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let location = locations.last else { return finish([]) }
    geocoder.reverseGeocodeLocation(location) { [weak self] marks, _ in
      let spot = marks?.first.flatMap { Self.describe($0) }
      let place: [String: Any] = [
        "name": spot?["name"] as? String ?? "Current location",
        "latitude": location.coordinate.latitude,
        "longitude": location.coordinate.longitude,
      ]
      self?.finish([place])
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    finish(FlutterError(code: "unavailable", message: "Your location is not available right now.", details: nil))
  }

  private static func describe(_ mark: CLPlacemark) -> [String: Any]? {
    guard let coordinate = mark.location?.coordinate else { return nil }
    var parts: [String] = []
    for part in [mark.name, mark.thoroughfare, mark.locality, mark.country] {
      if let part = part, !parts.contains(where: { $0.contains(part) }) {
        parts.append(part)
      }
    }
    return [
      "name": parts.joined(separator: ", "),
      "latitude": coordinate.latitude,
      "longitude": coordinate.longitude,
    ]
  }
}
