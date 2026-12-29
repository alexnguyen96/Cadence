import AVFoundation
import BackgroundTasks
import Flutter
import MediaPlayer
import UIKit
import UserNotifications
import background_downloader
import connectivity_plus
import flutter_secure_storage_darwin

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    CadenceSystem.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // The run without a screen makes room for the one with it.
    CadenceSystem.shared.stopLooking()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CadenceSystem") else {
      return
    }
    CadenceSystem.shared.attach(registrar.messenger())
  }
}

/// Notices of new episodes, and looking for them while the app is closed. See
/// lib/device/device.dart.
private final class CadenceSystem: NSObject, UNUserNotificationCenterDelegate {
  static let shared = CadenceSystem()
  private static let look = "io.github.alexnguyen96.cadence.look"

  /// To the app with its screens, once it runs.
  private var channel: FlutterMethodChannel?

  /// A notice was tapped before the app was there to hear of it.
  private var tapped: String?

  private lazy var sound = Sound()

  /// Runs without a screen, and what to do once it is through.
  private var engine: FlutterEngine?
  private var finish: ((Bool) -> Void)?

  func start() {
    UNUserNotificationCenter.current().delegate = self
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.look, using: .main) {
      [weak self] task in
      self?.look(task)
    }
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "cadence/system", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.answer(call, result) }
    self.channel = channel
    sound.watch { channel.invokeMethod("volume", arguments: $0) }
    if let tapped {
      channel.invokeMethod("open", arguments: tapped)
      self.tapped = nil
    }
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "watch":
      schedule()
      result(nil)
    case "ask":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        allowed, _ in
        DispatchQueue.main.async { result(allowed) }
      }
    case "notify":
      for notice in call.arguments as? [[String: String]] ?? [] { show(notice) }
      result(nil)
    case "done":
      result(nil)
      finish?(true)
    case "volume":
      result(sound.level)
    case "setVolume":
      if let level = call.arguments as? Double { sound.set(level) }
      result(nil)
    case "showsVolume":
      sound.shows(call.arguments as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func show(_ notice: [String: String]) {
    let content = UNMutableNotificationContent()
    content.title = notice["title"] ?? ""
    content.body = notice["text"] ?? ""
    content.sound = .default
    content.userInfo = ["open": notice["open"] ?? ""]
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: notice["id"] ?? "", content: content, trigger: nil))
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let open = response.notification.request.content.userInfo["open"] as? String {
      if let channel { channel.invokeMethod("open", arguments: open) } else { tapped = open }
    }
    completionHandler()
  }

  // Looking for new episodes. The system decides when; this only asks.

  private func schedule() {
    let request = BGAppRefreshTaskRequest(identifier: Self.look)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 45 * 60)
    try? BGTaskScheduler.shared.submit(request)
  }

  private func look(_ task: BGTask) {
    schedule()
    finish = { [weak self] good in
      self?.finish = nil
      self?.engine?.destroyContext()
      self?.engine = nil
      task.setTaskCompleted(success: good)
    }
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.finish?(false) }
    }
    if let channel {
      // The app only sleeps.
      channel.invokeMethod("refresh", arguments: nil) { [weak self] _ in self?.finish?(true) }
      return
    }
    let engine = FlutterEngine(name: "look", project: nil, allowHeadlessExecution: true)
    guard
      engine.run(withEntrypoint: "lookForEpisodes", libraryURI: "package:cadence/main.dart")
    else {
      finish?(false)
      return
    }
    self.engine = engine
    // Only what it needs: the player's plugins expect to be the only ones.
    if let r = engine.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") {
      FlutterSecureStorageDarwinPlugin.register(with: r)
    }
    if let r = engine.registrar(forPlugin: "BackgroundDownloaderPlugin") {
      BackgroundDownloaderPlugin.register(with: r)
    }
    if let r = engine.registrar(forPlugin: "ConnectivityPlusPlugin") {
      ConnectivityPlusPlugin.register(with: r)
    }
    FlutterMethodChannel(name: "cadence/system", binaryMessenger: engine.binaryMessenger)
      .setMethodCallHandler { [weak self] call, result in self?.answer(call, result) }
  }

  func stopLooking() {
    finish?(false)
  }
}

/// The iPhone's volume. Only a view of the system can change it. It stays out of
/// sight here: Cadence draws its own slider, and moves theirs.
private final class Sound {
  private let volume = MPVolumeView(frame: CGRect(x: -400, y: -400, width: 200, height: 40))
  private var watching: NSKeyValueObservation?

  var level: Double { Double(AVAudioSession.sharedInstance().outputVolume) }

  func watch(_ changed: @escaping (Double) -> Void) {
    watching = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) {
      _, change in
      guard let level = change.newValue else { return }
      DispatchQueue.main.async { changed(Double(level)) }
    }
  }

  private var window: UIWindow? {
    let all = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    return all.first { $0.isKeyWindow } ?? all.first
  }

  /// With this view in the window, the system leaves out its own sign.
  func shows(_ on: Bool) {
    if on { window?.addSubview(volume) } else { volume.removeFromSuperview() }
  }

  func set(_ level: Double) {
    if volume.superview == nil { shows(true) }
    for case let slider as UISlider in volume.subviews { slider.value = Float(level) }
  }
}
