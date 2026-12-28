import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate {
  // A book goes on playing while the window is closed.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag { mainFlutterWindow?.makeKeyAndOrderFront(nil) }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Notices of new episodes. See lib/device/device.dart.
final class CadenceSystem: NSObject, UNUserNotificationCenterDelegate {
  static let shared = CadenceSystem()
  private var channel: FlutterMethodChannel?

  func attach(_ messenger: FlutterBinaryMessenger) {
    UNUserNotificationCenter.current().delegate = self
    let channel = FlutterMethodChannel(name: "cadence/system", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.answer(call, result) }
    self.channel = channel
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "ask":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        allowed, _ in
        DispatchQueue.main.async { result(allowed) }
      }
    case "notify":
      for notice in call.arguments as? [[String: String]] ?? [] {
        let content = UNMutableNotificationContent()
        content.title = notice["title"] ?? ""
        content.body = notice["text"] ?? ""
        content.userInfo = ["open": notice["open"] ?? ""]
        UNUserNotificationCenter.current().add(
          UNNotificationRequest(identifier: notice["id"] ?? "", content: content, trigger: nil))
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    NSApp.activate(ignoringOtherApps: true)
    for window in NSApp.windows where window is MainFlutterWindow {
      window.makeKeyAndOrderFront(nil)
    }
    if let open = response.notification.request.content.userInfo["open"] as? String {
      channel?.invokeMethod("open", arguments: open)
    }
    completionHandler()
  }
}
