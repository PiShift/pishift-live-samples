import Flutter
import PushKit
import UIKit
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PKPushRegistryDelegate {
  private var voipRegistry: PKPushRegistry?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // After the plugins: a VoIP push that woke the app is delivered once this is set.
    let registry = PKPushRegistry(queue: .main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    voipRegistry = registry
  }

  func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  // iOS requires the call to reach CallKit before this returns, so it runs natively.
  func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP,
      let call = payload.dictionaryPayload["pishift"] as? [String: Any],
      let uuid = call["call_uuid"] as? String
    else {
      completion()
      return
    }
    let video = (call["video"] as? String) == "1"
    let data = flutter_callkit_incoming.Data(
      id: uuid, nameCaller: call["caller_name"] as? String ?? "", handle: call["caller"] as? String ?? "",
      type: video ? 1 : 0)
    data.appName = "PiShift Calls"
    data.supportsVideo = video
    data.audioSessionMode = video ? "videoChat" : "voiceChat"
    data.extra = ["pishift_push": call] as NSDictionary
    if let expires = (call["ring_expires_at"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }) {
      data.duration = max(1000, Int(expires.timeIntervalSinceNow * 1000))
    }
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.showCallkitIncoming(data, fromPushKit: true) {
      completion()
    }
  }
}
