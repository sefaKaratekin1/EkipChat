import AVFoundation
import Flutter
import MediaPlayer
import UIKit
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var isFeedAudioActive = false
  private var isCallActive = false

  private func disableSystemMediaControls() {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    let commandCenter = MPRemoteCommandCenter.shared()
    let commands: [MPRemoteCommand] = [
      commandCenter.playCommand,
      commandCenter.pauseCommand,
      commandCenter.togglePlayPauseCommand,
      commandCenter.stopCommand,
      commandCenter.nextTrackCommand,
      commandCenter.previousTrackCommand,
      commandCenter.changePlaybackPositionCommand,
    ]
    for command in commands {
      command.isEnabled = false
      command.removeTarget(nil)
    }
  }

  private func configureFeedAudioSession() {
    isFeedAudioActive = true
    disableSystemMediaControls()
    guard !isCallActive else { return }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      // Best-effort iOS audio session setup; never crash if unavailable.
    }
  }

  private func releaseFeedAudioSession(deactivate: Bool) {
    isFeedAudioActive = false
    disableSystemMediaControls()
    guard deactivate && !isCallActive else { return }
    do {
      try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    } catch {
      // Ignore deactivation error if another audio pipeline is tearing down.
    }
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    if isFeedAudioActive && !isCallActive {
      releaseFeedAudioSession(deactivate: true)
    }
    super.applicationWillResignActive(application)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    if isFeedAudioActive && !isCallActive {
      releaseFeedAudioSession(deactivate: true)
    }
    super.applicationDidEnterBackground(application)
  }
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

      let audioChannel = FlutterMethodChannel(
        name: "com.ekipchat/audio_session",
        binaryMessenger: messenger
      )
      audioChannel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(false)
          return
        }
        switch call.method {
        case "configureFeedAudio":
          self.configureFeedAudioSession()
          result(true)
        case "releaseFeedAudio":
          let args = call.arguments as? [String: Any]
          let deactivate = args?["deactivate"] as? Bool ?? true
          self.releaseFeedAudioSession(deactivate: deactivate)
          result(true)
        case "setCallActive":
          let args = call.arguments as? [String: Any]
          self.isCallActive = args?["active"] as? Bool ?? false
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return launched
  }
}
