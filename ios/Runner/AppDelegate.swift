import Flutter
import UIKit
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { (registry) in
      GeneratedPluginRegistrant.register(with: registry)
    }
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
    GeneratedPluginRegistrant.register(with: self)
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    let messenger = (window?.rootViewController as? FlutterViewController)?.binaryMessenger
      ?? self.registrar(forPlugin: "EkipChatDeviceId")?.messenger()
    if let messenger = messenger {
      let deviceChannel = FlutterMethodChannel(
        name: "com.ekipchat/device_id",
        binaryMessenger: messenger
      )
      deviceChannel.setMethodCallHandler { call, result in
        if call.method == "getNativeDeviceId" {
          result(UIDevice.current.identifierForVendor?.uuidString)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return launched
  }
}
