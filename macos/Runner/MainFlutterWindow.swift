import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1120, height: 780))
    self.contentMinSize = NSSize(width: 380, height: 560)
    self.center()
    // Opens where it was closed. The app's first name, so that this still works.
    self.setFrameAutosaveName("Cadence")

    RegisterGeneratedPlugins(registry: flutterViewController)
    CadenceSystem.shared.attach(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
