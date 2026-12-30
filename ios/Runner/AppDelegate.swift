import ARKit
import Flutter
import UIKit
import simd

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var gazeHandler: ArkitGazeHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()
    let handler = ArkitGazeHandler()
    self.gazeHandler = handler

    let controlChannel = FlutterMethodChannel(
      name: "com.mstar96.pandareader/gaze_control",
      binaryMessenger: messenger
    )
    controlChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        result(ARFaceTrackingConfiguration.isSupported)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let streamChannel = FlutterEventChannel(
      name: "com.mstar96.pandareader/gaze_stream",
      binaryMessenger: messenger
    )
    streamChannel.setStreamHandler(handler)
  }
}

final class ArkitGazeHandler: NSObject, FlutterStreamHandler, ARSessionDelegate {
  private var session: ARSession?
  private var eventSink: FlutterEventSink?
  private var lastEmitUptime: TimeInterval = 0
  private let minEmitInterval: TimeInterval = 0.05 // 限频 20Hz，兼顾响应速度与续航

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    guard ARFaceTrackingConfiguration.isSupported else {
      return FlutterError(
        code: "UNSUPPORTED",
        message: "当前设备不支持原深感面部追踪",
        details: nil
      )
    }

    self.eventSink = events
    let arSession = session ?? ARSession()
    arSession.delegate = self
    self.session = arSession

    let config = ARFaceTrackingConfiguration()
    config.isLightEstimationEnabled = false
    arSession.run(config, options: [.resetTracking, .removeExistingAnchors])
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    session?.pause()
    eventSink = nil
    return nil
  }

  func session(_ session: ARSession, didUpdate frame: ARFrame) {
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastEmitUptime >= minEmitInterval else { return }

    guard let faceAnchor = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first else {
      return
    }
    lastEmitUptime = now

    let bs = faceAnchor.blendShapes
    let downL = bs[.eyeLookDownLeft]?.doubleValue ?? 0.0
    let downR = bs[.eyeLookDownRight]?.doubleValue ?? 0.0
    let upL = bs[.eyeLookUpLeft]?.doubleValue ?? 0.0
    let upR = bs[.eyeLookUpRight]?.doubleValue ?? 0.0
    let outL = bs[.eyeLookOutLeft]?.doubleValue ?? 0.0
    let outR = bs[.eyeLookOutRight]?.doubleValue ?? 0.0
    let inL = bs[.eyeLookInLeft]?.doubleValue ?? 0.0
    let inR = bs[.eyeLookInRight]?.doubleValue ?? 0.0
    let blinkL = bs[.eyeBlinkLeft]?.doubleValue ?? 0.0
    let blinkR = bs[.eyeBlinkRight]?.doubleValue ?? 0.0

    let lookDown = (downL + downR) * 0.5
    let lookUp = (upL + upR) * 0.5
    let lookRight = (outL + inR) * 0.5
    let lookLeft = (inL + outR) * 0.5
    let blink = max(blinkL, blinkR)
    let blendY = lookDown - lookUp * 0.6
    let blendX = lookRight - lookLeft

    // 融合 3D 视线射线落在手机屏幕平面（z=0）沿「额头→下巴」与「左→右」方向的物理距离（米）
    // 同时捕捉眼球转动与轻微低头/偏头，且天然免疫横竖屏切换与躺姿重力变化
    var rawY = blendY
    var rawX = blendX
    var screenDownMeters = 0.0
    var screenRightMeters = 0.0

    let faceInCam = simd_mul(simd_inverse(frame.camera.transform), faceAnchor.transform)
    let eyeMidLocal = (faceAnchor.leftEyeTransform.columns.3 + faceAnchor.rightEyeTransform.columns.3) * 0.5
    let eyeOriginCam = simd_mul(faceInCam, simd_float4(eyeMidLocal.x, eyeMidLocal.y, eyeMidLocal.z, 1.0))
    let lookAtCam = simd_mul(
      faceInCam,
      simd_float4(faceAnchor.lookAtPoint.x, faceAnchor.lookAtPoint.y, faceAnchor.lookAtPoint.z, 1.0)
    )
    let rayDir = lookAtCam - eyeOriginCam

    if abs(rayDir.z) > 0.01 {
      let t = -eyeOriginCam.z / rayDir.z
      if t > 0.0 && t < 15.0 {
        let hitX = eyeOriginCam.x + t * rayDir.x
        let hitY = eyeOriginCam.y + t * rayDir.y

        // faceInCam.columns.1 为人脸局部 +Y（下巴→额头）在相机坐标中的方向
        let upX = faceInCam.columns.1.x
        let upY = faceInCam.columns.1.y
        let upNorm = hypot(upX, upY)
        if upNorm > 0.25 {
          let unitUpX = upX / upNorm
          let unitUpY = upY / upNorm
          screenDownMeters = Double(-(hitX * unitUpX + hitY * unitUpY))
          let rayY = max(-0.25, min(1.0, screenDownMeters * 3.5))
          rawY = blendY * 0.55 + rayY * 0.45
        }

        // faceInCam.columns.0 为人脸局部 +X（人脸左侧→右侧）在相机坐标中的方向
        let rightX = faceInCam.columns.0.x
        let rightY = faceInCam.columns.0.y
        let rightNorm = hypot(rightX, rightY)
        if rightNorm > 0.25 {
          let unitRightX = rightX / rightNorm
          let unitRightY = rightY / rightNorm
          screenRightMeters = Double(hitX * unitRightX + hitY * unitRightY)
          let rayX = max(-1.0, min(1.0, screenRightMeters * 3.5))
          rawX = blendX * 0.55 + rayX * 0.45
        }
      }
    }

    let payload: [String: Any] = [
      "rawY": rawY,
      "rawX": rawX,
      "blendY": blendY,
      "blendX": blendX,
      "rayDown": screenDownMeters,
      "rayRight": screenRightMeters,
      "blink": blink,
      "tracked": faceAnchor.isTracked,
      "ts": Int(Date().timeIntervalSince1970 * 1000)
    ]

    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(payload)
    }
  }

  func session(_ session: ARSession, didFailWithError error: Error) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(
        FlutterError(
          code: "ARKIT_ERROR",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }
}