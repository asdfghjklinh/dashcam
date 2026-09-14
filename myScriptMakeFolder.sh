# 1. Tạo thư mục Assets
mkdir -p assets/models assets/sounds
mkdir -p android/app/src/main/assets

# 2. Tạo các thư mục Dart ở tầng Flutter (lib)
mkdir -p lib/core/constants lib/core/services lib/core/utils \
         lib/features/dashcam/controllers lib/features/dashcam/providers lib/features/dashcam/presentation/screens lib/features/dashcam/presentation/widgets lib/features/dashcam/presentation/services \
         lib/features/gallery/presentation/screens lib/features/gallery/presentation/widgets \
         lib/features/ads/providers lib/features/ads/presentation/widgets \
         lib/features/premium/presentation/screens \
         lib/features/settings/providers lib/features/settings/presentation/screens \
         lib/widgets

touch lib/main.dart \
      lib/core/constants/app_colors.dart \
      lib/core/constants/app_styles.dart \
      lib/core/services/service_ad.dart \
      lib/core/services/service_iap.dart \
      lib/core/services/service_audio.dart \
      lib/core/services/service_orientation.dart \
      lib/core/utils/formatters.dart \
      lib/core/utils/orientation_helper.dart \
      lib/features/dashcam/controllers/controller_dashcam_native.dart \
      lib/features/dashcam/controllers/controller_orientation.dart \
      lib/features/dashcam/providers/provider_dashcam_ui.dart \
      lib/features/dashcam/providers/provider_gps.dart \
      lib/features/dashcam/presentation/screens/screen_dashcam_home.dart \
      lib/features/dashcam/presentation/screens/screen_fullscreen.dart \
      lib/features/dashcam/presentation/widgets/widget_camera_preview.dart \
      lib/features/dashcam/presentation/widgets/widget_camera_controls.dart \
      lib/features/dashcam/presentation/widgets/widget_video_player_dialog.dart \
      lib/features/dashcam/presentation/widgets/widget_iphone_record_button.dart \
      lib/features/dashcam/presentation/widgets/widget_video_album_sheet.dart \
      lib/features/gallery/presentation/screens/screen_video_gallery.dart \
      lib/features/gallery/presentation/screens/screen_video_player.dart \
      lib/features/gallery/presentation/widgets/widget_video_item.dart \
      lib/features/dashcam/presentation/services/thumbnail_service.dart \
      lib/features/ads/providers/provider_ad.dart \
      lib/features/ads/presentation/widgets/widget_banner_ad.dart \
      lib/features/ads/presentation/widgets/widget_app_open_ad.dart \
      lib/features/premium/presentation/screens/screen_premium.dart \
      lib/features/settings/providers/provider_settings.dart \
      lib/features/settings/presentation/screens/screen_settings.dart \
      lib/widgets/widget_main_tab.dart \
      lib/widgets/widget_responsive_layout.dart

# 4. Tạo thư mục và file Native Android (Kotlin)
# (Lưu ý: Thay 'com/example/dashcam_app' bằng package_name tương ứng của bạn nếu khác)
PACKAGE_DIR="android/app/src/main/kotlin/hnit/nvh/dashcam"
mkdir -p $PACKAGE_DIR/camera $PACKAGE_DIR/gpu

touch $PACKAGE_DIR/camera/CameraNativeManager.kt
touch $PACKAGE_DIR/camera/MediaPipeDetector.kt
touch $PACKAGE_DIR/gpu/GpuVideoEncoder.kt
touch $PACKAGE_DIR/gpu/OpenGLRenderer.kt

# 5. Tạo các file Native iOS (Swift)
touch ios/Runner/CameraNativeManager.swift
touch ios/Runner/CoreMLVisionDetector.swift
touch ios/Runner/MetalVideoEncoder.swift