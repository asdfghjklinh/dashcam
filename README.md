# aDashcam – tầng Dart

```
packages/app_kit_firebase/  Firebase Analytics cho app_kit (dùng lại được)
packages/app_kit/        dùng lại cho app khác
  analytics/             giao diện Analytics (không phụ thuộc SDK nào)
  settings/              SettingsController, SetApp, WireEnum
  orientation/           cảm biến, OrientedBox, OrientedGlyph
  shell/                 AppShell (appbar, content, tabbar)
  widgets/               section, switch, choice, option sheet, cài đặt chung
  l10n/, app/            ngôn ngữ, KitApp (theme + locale)
lib/
  dashcam/               SetSys, CameraBridge, DashcamController, AlertPlayer
  media/                 thư viện video, ảnh thu nhỏ, cài đặt Thư viện
  features/              home, gallery (lưới + trình xem), premium, settings
```

## Cài đặt

Cần Flutter 3.47+ (gói `cupertino_ui`).

1. Sao lưu dự án, chép `lib/`, `packages/`, `assets/`, `test/` và `pubspec.yaml` vào.
   Gộp các dependency cũ còn cần vào `pubspec.yaml`.
2. `flutter pub get && flutter analyze && flutter test`
3. Chép file âm thanh vào `assets/sounds/`.

## iOS – `ios/Runner/Info.plist`

```xml
<key>UISupportedInterfaceOrientations</key>
<array><string>UIInterfaceOrientationPortrait</string></array>
<key>UISupportedInterfaceOrientations~ipad</key>
<array><string>UIInterfaceOrientationPortrait</string></array>
<key>UIRequiresFullScreen</key><true/>
<key>NSMotionUsageDescription</key>
<string>Dùng cảm biến để xoay nội dung theo hướng cầm máy.</string>
<key>NSMicrophoneUsageDescription</key>
<string>Ghi âm cùng video.</string>
<key>NSCameraUsageDescription</key>
<string>Quay video hành trình.</string>
<key>NSLocationWhenInUseUsageDescription</key>
<string>Hiển thị tốc độ trên video.</string>
<key>CFBundleLocalizations</key>
<array><string>en</string><string>vi</string></array>
```

## iOS – code native

Chép các file trong `ios_native/Runner/` đè vào `ios/Runner/`. File mới so với dự án cũ
phải được thêm vào target Runner bằng Xcode (Add Files to "Runner").

Thư viện làm hoàn toàn ở Dart, không cần code native riêng. Ảnh thu nhỏ tạo bằng
`fc_native_video_thumbnail`, lưu ở `Documents/Recordings/.thumbnails/`; thời lượng và âm thanh
đọc từ cấu trúc file MP4/MOV (kể cả ghi theo mảnh). Phát video dùng `video_player`, chia sẻ dùng `share_plus`.

## Android – `AndroidManifest.xml`

Trên `<activity>`: `android:screenOrientation="portrait"`.
Từ Android 16, màn hình lớn (tablet, màn hình gập mở) có thể bỏ qua khoá hướng; cần kiểm thử riêng.

Android cần thêm quyền `CAMERA` và `RECORD_AUDIO`.

## Tinh chỉnh

- Chiều cao thanh: `AppShell(navBarOffset: 8, tabBarOffset: 6)`
- Vị trí đồng hồ / nút quay: `HomeTab(timerTopOffset: 48, recordBottomOffset: 24)`

## Firebase Analytics

Cấu hình (iOS):

1. Firebase console: tạo project (bật Google Analytics), thêm app iOS đúng Bundle ID.
2. Tải `GoogleService-Info.plist`, kéo vào target Runner bằng Xcode. Không cần sửa AppDelegate.
3. Deployment target iOS 15.0 trở lên.
4. `Info.plist`: tắt ghi màn hình tự động (app Flutter chỉ có một view controller):
   `<key>FirebaseAutomaticScreenReportingEnabled</key><false/>`
5. Xem trực tiếp trong DebugView: thêm launch argument `-FIRDebugEnabled` trong scheme.

Thiếu file cấu hình thì app vẫn chạy, chỉ không gửi gì.

| Sự kiện | Tham số chính |
|---|---|
| `record_start` | resolution, perf_mode, car_level, lane_level, audio_requested, has_audio, road_type, speed_alert |
| `record_end` | end_reason, file_ok, duration_s, size_mb, width, height, fps, has_audio, distance_alerts, speed_alerts, cài đặt lúc quay |
| `record_error` | stage (start/stop/file), code |
| `camera_error` | stage (init/native/other), code |
| `mic_permission` | result |
| `compute_tune` | state, choice |
| `video_share`, `video_delete` | count, failed |
| `screen_view` | home, gallery, premium, settings, debug |

`end_reason`: `user`, `background`, `interrupted`, `camera_error`, `stop_failed`, `app_closed`
(app bị tắt/crash/hết pin, gửi ở lần mở sau), hoặc giá trị native gửi.

Cài mới: Firebase tự ghi `first_open`. Gỡ app: `app_remove` chỉ có trên Android.

Để dùng tham số trong báo cáo, đăng ký ở Analytics → Custom definitions
(chữ: end_reason, resolution, perf_mode, code, stage; số: duration_s, fps, size_mb).


## Remote Config và thông báo cập nhật

Firebase console → Remote Config: tạo hai tham số kiểu JSON rồi **Publish**.

| Tham số | Ai đọc |
|---|---|
| `app_update_ios` | chỉ iOS |
| `app_update_android` | chỉ Android |

Hai biến cùng định dạng và độc lập nhau. Chỉ sửa biến của nền tảng vừa phát hành.
Để trống thì nền tảng đó không hiện gì.

```json
{
  "latest": "18.4.0",
  "min_supported": "10.0.0",
  "force_versions": ["12.3.2", "13.1.0"],
  "optional_versions": ["10.6.0", "15.3.6"],
  "message": "Phiên bản mới đã có nhiều cải tiến."
}
```

- Phiên bản hiện tại là phần trước dấu `+` của `version` trong `pubspec.yaml`.
- Kiểm tra khi mở app và khi quay lại app. Đang quay thì đợi dừng quay mới hiện.
- Bản release tải mới tối đa 1 lần mỗi giờ; bản debug tải mỗi lần.
- Thiếu `latest` hoặc JSON sai: không hiện gì.
- Chỉ sửa `latest` sau khi bản mới đã tải được trên store của nền tảng đó.
- "Để sau" được nhớ theo `latest`; chỉ hỏi lại khi `latest` cao hơn.
- Điền App Store ID trong `lib/store_link.dart`.

Thêm biến mới: thêm mặc định ở `main.dart`, đọc bằng `RemoteConfig.instance.getString/getBool/getInt/getDouble`.

## Phản hồi và phiên bản (Cài đặt chung)

- Thư gửi tới `supportEmail` trong `lib/support_mail.dart`: thử Gmail, rồi app thư mặc định, cuối cùng
  hiện địa chỉ để sao chép.
- Dòng phiên bản đổi thành "Cập nhật ứng dụng a.b.c → x.y.z" khi `latest` cao hơn. Bấm vào mở store.
- Đang quay thì cả hai dòng bị mờ, vì rời app sẽ dừng quay.
- Android, thêm vào `AndroidManifest.xml` (ngoài thẻ `<application>`):

```xml
<queries>
  <package android:name="com.google.android.gm" />
  <intent>
    <action android:name="android.intent.action.SENDTO" />
    <data android:scheme="mailto" />
  </intent>
</queries>
```
