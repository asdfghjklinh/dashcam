# Dashcam – tầng Dart

```
packages/app_kit/        dùng lại cho app khác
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
