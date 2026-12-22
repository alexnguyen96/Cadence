import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1080, height: 760))
    self.contentMinSize = NSSize(width: 380, height: 560)
    self.center()
    // Opens where it was closed.
    self.setFrameAutosaveName("Cadence")

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
