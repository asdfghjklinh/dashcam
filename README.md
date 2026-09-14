# dashcam

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

```
dashcam_app/
├── assets/
│   ├── models/
│   └── sounds/
├── android/
│   └── app/
│       └── src/
│           └── main/
│               ├── assets/
│               │   └── efficientdet_lite0.tflite
│               └── kotlin/com/app/dashcam/
│                   ├── MainActivity.kt
│                   ├── camera/
│                   │   ├── CameraNativeManager.kt
│                   │   └── MediaPipeDetector.kt
│                   └── gpu/
│                       ├── GpuVideoEncoder.kt
│                       └── OpenGLRenderer.kt
├── ios/
│   └── Runner/
│       ├── AppDelegate.swift
│       ├── CameraNativeManager.swift
│       ├── MetalVideoEncoder.swift
│       ├── SceneDelegate.swift
│       ├── TFLiteDetector.swift
│       ├── TelemetryOverlayRenderer.swift
│       └── efficientdet_lite0.tflite
│

lib/
├── main.dart
│
├── core/                                   # Các tài nguyên chung cho toàn bộ app
│   ├── constants/
│   │   ├── app_colors.dart
│   │   └── app_styles.dart
│   ├── services/                           # Services độc lập, tương tác với SDK/Native
│   │   ├── service_ad.dart                 # Ads SDK (Open App, Banner, Interstitial, Rewarded)
│   │   ├── service_iap.dart                # In-App Purchase
│   │   ├── service_audio.dart              # Audio alert cảnh báo khoảng cách
│   │   └── service_orientation.dart        # Theo dõi hướng thiết bị qua Gyroscope/Accelerometer
│   └── utils/
│       ├── formatters.dart                 # Format thời gian, vận tốc, tọa độ
│       └── orientation_helper.dart         # Tính toán góc xoay UI (0, 90, 180, 270 độ)
│
├── features/                               # Chia theo từng Feature chính của App
│   ├── dashcam/                            # Feature chính: Camera, Preview, Record, Overlay
│   │   ├── controllers/
│   │   │   ├── controller_dashcam_native.dart  # Bridge gọi Native GPU (Record / Render)
│   │   │   └── controller_orientation.dart     # Quản lý hướng máy & hướng video khi nhấn Record
│   │   ├── providers/
│   │   │   ├── provider_dashcam_ui.dart        # Trạng thái UI: thu nhỏ camera, toggle fullscreen
│   │   │   └── provider_gps.dart               # Tọa độ, vận tốc real-time
│   │   └── presentation/
│   │       ├── screens/
│   │       │   ├── screen_dashcam_home.dart    # Màn hình chính (Responsive Dọc & Ngang)
│   │       │   ├── screen_main_tab.dart        # Bottom Tabbar (Home, Premium, Settings)
│   │       │   └── screen_fullscreen.dart      # Fullscreen xem/quay (xử lý back button overlay)
│   │       └── widgets/
│   │           ├── widget_camera_preview.dart  # Native Video Stream Preview
│   │           ├── widget_camera_controls.dart # Nút record, nút fullscreen (xoay icon theo hướng)
│   │           └── widget_video_album_sheet.dart# Section Album (co giãn khi bấm mũi tên)
│   │
│   ├── gallery/                            # Feature: Xem lại danh sách & xem video
│   │   └── presentation/
│   │       ├── screens/
│   │       │   ├── screen_video_gallery.dart
│   │       │   └── screen_video_player.dart
│   │       └── widgets/
│   │           └── widget_video_item.dart
│   │
│   ├── ads/                                # Feature: Ads Management & Premium Status
│   │   ├── providers/
│   │   │   └── provider_ad.dart            # Quản lý hiển thị Ad dựa trên Premium Status
│   │   └── presentation/
│   │       └── widgets/
│   │           ├── widget_banner_ad.dart   # Banner Ad tự thích ứng theo bố cục Dọc/Ngang
│   │           └── widget_app_open_ad.dart
│   │
│   ├── premium/                            # Feature: Mua Premium (IAP)
│   │   └── presentation/
│   │       └── screens/
│   │           └── screen_premium.dart
│   │
│   └── settings/                           # Feature: Cài đặt app
│       ├── providers/
│       │   └── provider_settings.dart      # Cấu hình độ phân giải, định dạng lưu...
│       └── presentation/
│           └── screens/
│               └── screen_settings.dart
│
└── widgets/                                # UI Components chung tái sử dụng toàn app
    ├── widget_main_tab.dart                # Bottom/Side Navigation Bar (chuyển dạng dọc/ngang)
    └── widget_responsive_layout.dart       # Wrapper kiểm tra Orientation để render UI phù hợp
```


### - Tầng Native Android (Kotlin):
* `MediaPipeDetector.kt`: Chạy mô hình `efficientdet_lite0.tflite` ở luồng Async để trả về Bounding Box $(x, y, w, h)$.
* `OpenGLRenderer.kt`: Vẽ hình ảnh Camera + đè các khung Bounding Box + khoảng cách + thông số GPS/Vận tốc trực tiếp lên GPU Texture.
* `GpuVideoEncoder.kt`: Nhận Texture từ OpenGL và đẩy vào `MediaCodec` nén thẳng thành `.mp4`.
* `CameraNativeManager.kt`: Quản lý lifecycle CameraX và cầu nối `MethodChannel` gửi `TextureID` lên Flutter.

### - Tầng Native iOS (Swift):
* `CoreMLVisionDetector.swift`: Gọi Apple Neural Engine (ANE) xử lý nhận diện vật thể bằng `Vision` + `CoreML`.
* `MetalVideoEncoder.swift`: Dùng Metal/CoreImage vẽ Overlay và nén bằng `AVAssetWriter`.
* `CameraNativeManager.swift`: Quản lý `AVCaptureSession` và tương tác với Flutter.

### - Tầng Flutter (Dart):
* `dashcam_native_controller.dart`: Gọi lệnh `initialize`, `startRecording`, `stopRecording` xuống Native.
* `camera_preview_screen.dart`: Chứa `Texture(textureId: id)` nhận luồng xem trực tiếp từ GPU Native và nút bấm Start/Stop.
* `gps_provider.dart`: Cung cấp vận tốc, tọa độ real-time để gửi xuống Native Renderer.


