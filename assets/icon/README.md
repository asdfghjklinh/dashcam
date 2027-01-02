dart run flutter_launcher_icons && dart run flutter_native_splash:create


###################################################################################################
###### TẠO APP ICON ######

- Tạo thư mục assets/icon/ ở thư mục gốc của dự án Flutter và chép file ảnh vào đó (ví dụ: assets/icon/icon_1024x1024_rim_highlight_3.png)

- pubspec.yaml: thêm thư viện flutter_launcher_icons vào mục dev_dependencies, sau đó cấu hình đường dẫn ảnh ở cuối file:

```
dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_launcher_icons: ^0.14.3 # Kiểm tra bản mới nhất trên pub.dev

flutter_launcher_icons:
  android: "launcher_icon"
  ios: true
  image_path: "assets/icon/icon_1024x1024_rim_highlight_3.png"
  min_sdk_android: 21
  remove_alpha_ios: true # Bắt buộc: Xóa nền trong suốt để tránh bị App Store từ chối
```

- Chạy lệnh tạo icon tự động:

```
flutter pub get
dart run flutter_launcher_icons
```

- Tùy chỉnh nâng cao cho từng nền tảng (Nếu cần)
  + Android Adaptive Icon (Tránh bị cắt góc trên các dòng máy Android đời mới): Nếu icon của bạn có logo nằm sát viền và dễ bị bo tròn cắt mất chi tiết, hãy tách làm 2 lớp (1 ảnh nền + 1 ảnh logo ở giữa) và cấu hình thêm:
  ```
  flutter_launcher_icons:
    android: "launcher_icon"
    ios: true
    image_path: "assets/icon/icon_1024x1024_rim_highlight_3.png"
    adaptive_icon_background: "#FFFFFF" # Hoặc đường dẫn tới ảnh nền
    adaptive_icon_foreground: "assets/icon/app_icon_foreground.png"
  ```
  + iOS 18+ Dark Mode Icon (Icon chế độ tối): Hiện tại flutter_launcher_icons tạo bản icon tiêu chuẩn. Nếu bạn muốn thêm bản Dark Icon có viền sáng chuẩn như Gmail/ChatGPT cho iOS 18:
  • Mở thư mục ios/Runner.xcworkspace bằng Xcode.
  • Vào mục Runner > Assets > chọn AppIcon.
  • Ở bảng thuộc tính bên phải (Inspector), đổi mục Appearances từ None thành Any, Dark.
  • Kéo thả file ảnh icon chế độ tối (1024x1024 px) vào ô Dark vừa hiện ra.


###################################################################################################
###### TẠO SPLASH ICON ######

- pubspec.yaml: Thêm flutter_native_splash vào mục dependencies (hoặc dev_dependencies nếu bạn không dùng hàm giữ màn hình chờ trong code):

```
dependencies:
  flutter:
    sdk: flutter
  flutter_native_splash: ^2.4.4 # Kiểm tra bản mới nhất trên pub.dev
```

- Cấu hình màn hình chờ: Tạo một file mới tên là flutter_native_splash.yaml ngay tại thư mục gốc của dự án (ngang hàng với pubspec.yaml) để giữ code gọn gàng:

```
flutter_native_splash:
  # 1. Cấu hình chung (iOS & Android dưới 12)
  color: "#FFFFFF" # Màu nền bắt buộc (mã Hex)
  image: assets/splash/logo.png # Đường dẫn ảnh logo ở giữa

  # Tùy chọn chế độ tối (Dark Mode - tự đổi theo cài đặt hệ thống)
  color_dark: "#121212"
  image_dark: assets/splash/logo_dark.png

  # 2. Cấu hình riêng cho Android 12 trở lên (Bắt buộc phải có để không bị lỗi icon)
  android_12:
    color: "#FFFFFF"
    image: assets/splash/logo_android12.png
    icon_background_color: "#FFFFFF" # Màu nền tròn bao quanh logo (tùy chọn)

    # Dark mode cho Android 12+
    color_dark: "#121212"
    image_dark: assets/splash/logo_android12_dark.png
    icon_background_color_dark: "#121212"

  # 3. Tùy chỉnh hiển thị
  fullscreen: true # Ẩn thanh trạng thái (status bar) lúc mở app
  web: false # Tắt nếu không build web

```

- Chạy lệnh khởi tạo:

```
flutter pub get
dart run flutter_native_splash:create
```

- xóa sạch cấu hình này: dart run flutter_native_splash:remove


- Giữ màn hình chờ lâu hơn (Tùy chọn): Mặc định, màn hình chờ sẽ tắt ngay khi Flutter vẽ xong khung hình đầu tiên. Nếu bạn cần giữ màn hình chờ lại vài giây để app tải dữ liệu khởi tạo (như kiểm tra token đăng nhập, tải cấu hình), hãy thêm đoạn sau vào file lib/main.dart


```
import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

void main() async {
  WidgetsBinding widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  
  // 1. Giữ màn hình chờ lại
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  // 2. Chạy các tác vụ khởi tạo của bạn ở đây (Firebase, SharedPreferences, API...)
  await initAppServices();

  // 3. Tắt màn hình chờ khi đã sẵn sàng
  FlutterNativeSplash.remove();

  runApp(const MyApp());
}

```




























