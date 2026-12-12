import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {
    
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        
        // 1. Đăng ký tất cả các Plugin chính thức của Flutter
        GeneratedPluginRegistrant.register(with: self)
        
        // 2. Đăng ký Channel Native Dashcam thông qua Registrar chuẩn
        if let registrar = self.registrar(forPlugin: "DashcamRecorderPlugin") {
            DashcamRecorderPlugin.register(with: registrar)
        }
        
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}

// 🟢 Tách riêng Plugin Handler để tránh xung đột Protocol với AppDelegate
class DashcamRecorderPlugin: NSObject, FlutterPlugin {
    private static let CHANNEL = "com.app.dashcam/recorder"
    private var cameraManager: CameraNativeManager?
    private var methodChannel: FlutterMethodChannel?
    
    init(registrar: FlutterPluginRegistrar) {
        self.cameraManager = CameraNativeManager(textureRegistry: registrar.textures())
        super.init()
        
        // Native chỉ báo SỰ KIỆN; tầng Dart quyết định phát âm thanh gì (và có phát hay không theo soundAlert)
        self.cameraManager?.onSafetyAlert = { [weak self] payload in
            DispatchQueue.main.async {
                self?.methodChannel?.invokeMethod("onSafetyAlert", arguments: payload)
            }
        }
        self.cameraManager?.onLaneStatus = { [weak self] payload in
            DispatchQueue.main.async {
                self?.methodChannel?.invokeMethod("onLaneStatus", arguments: payload)
            }
        }
    }
    
    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: CHANNEL, binaryMessenger: registrar.messenger())
        let instance = DashcamRecorderPlugin(registrar: registrar)
        instance.methodChannel = channel
        registrar.addMethodCallDelegate(instance, channel: channel)
    }
    
    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let cameraManager = self.cameraManager else {
            result(FlutterError(code: "UNAVAILABLE", message: "CameraManager chưa sẵn sàng", details: nil))
            return
        }
        
        switch call.method {
        case "initializeCamera":
            let args = call.arguments as? [String: Any]
            cameraManager.applySettings(args)
            cameraManager.initializeCamera { textureId in
                if let textureId = textureId {
                    result(textureId)
                } else {
                    result(FlutterError(code: "INIT_ERROR", message: "Khởi tạo Camera iOS thất bại", details: nil))
                }
            }
            
        case "updateSettings":
            guard let args = call.arguments as? [String: Any] else {
                result(FlutterError(code: "INVALID_ARGS", message: "Arguments must be a map", details: nil))
                return
            }
            cameraManager.applySettings(args)
            result(true)
            
            
        case "startRecording":
            if let args = call.arguments as? [String: Any],
               let path = args["path"] as? String {
                cameraManager.applySettings(args)
                let success = cameraManager.startRecording(filePath: path)
                result(success)
            } else {
                result(FlutterError(code: "INVALID_PATH", message: "Đường dẫn không hợp lệ", details: nil))
            }
            
        case "stopRecording":
            cameraManager.stopRecording { success in
                result(success)
            }
            
        case "dispose":
            cameraManager.dispose()
            result(true)
            
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
