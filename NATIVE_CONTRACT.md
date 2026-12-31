# Giao tiếp Dart ↔ Native (iOS và Android dùng chung)

MethodChannel `dashcam/camera`. Định nghĩa tại:
`lib/dashcam/camera_bridge.dart` (Dart) và `DashcamContract.swift` (iOS).

## Dart → Native

| Method | Tham số | Thành công |
|---|---|---|
| `initializeCam` | settings | `{textureId, previewWidth, previewHeight, viewOrientation, microphonePermission}` |
| `applySettings` | settings | `null` |
| `startRecording` | `{path}` | `{hasAudio, viewOrientation}` |
| `stopRecording` | – | `{path}` |
| `dispose` | – | `null` |
| `getMicrophonePermission` | – | `"granted"\|"notDetermined"\|"denied"` |
| `requestMicrophonePermission` | – | như trên, sau khi người dùng trả lời |
| `openAppSettings` | – | `null` |

- `initializeCam` phải idempotent; xin quyền camera, rồi quyền micro nếu chưa hỏi.
- `denied` nghĩa là hộp thoại hệ thống không hiện được nữa (Android: bị từ chối vĩnh viễn).
- Dart chọn đường dẫn file (`RecordingStore`); native ghi đúng vào đó.
- `startRecording` ghi âm khi `recordAudio` bật và có quyền; nếu không vẫn quay, trả `hasAudio: false`.
- Thất bại: trả lỗi kèm một mã bên dưới (iOS `FlutterError`, Android `result.error`).

## Mã lỗi

`PERMISSION_DENIED`, `CAMERA_UNAVAILABLE`, `NOT_INITIALIZED`, `BAD_ARGUMENTS`,
`ALREADY_RECORDING`, `NOT_RECORDING`, `RECORDING_FAILED`.
Dart tự thêm `NOT_IMPLEMENTED`, `UNKNOWN`. Câu hiển thị nằm ở `strings.dart`, khoá `error.<MÃ>`.

## Native → Dart (gọi trên main thread)

| Method | Tham số |
|---|---|
| `onSafetyAlert` | `{reason: "distance"\|"ttc", distance, unit: "m"\|"ft", laneConfidence}` |
| `onLaneStatus` | `{enabled, trusted, confidence, minConfidence, source}` |
| `onPreviewChanged` | như kết quả `initializeCam` |
| `onRecordingStateChanged` | `{isRecording, path?, reason?}` (chỉ khi native tự dừng; `reason`: `background`, `audio_in_use`, `camera_in_use`, `system_pressure`, `camera_error`, `interrupted`, chỉ dùng cho analytics) |
| `onError` | `{code, message}` |
| `onViewOrientationChanged` | `{orientation: "portraitUp"\|"landscapeLeft"\|"landscapeRight"}`, chỉ khi UI cần đổi |

Native đã xét `soundDistanceAlert` trước khi gửi `onSafetyAlert`.

## settings

`aiDetectCar`, `showCarBounding`, `boundingLabel`, `aiDetectLane`, `showLaneBounding`,
`soundDistanceAlert`, `roadType`, `resolution`, `performanceMode`, `speedUnit`, `recordAudio`,
`appName`, `laneRunPattern` (có thể null), `detectScheduleMode`,
`orientation` (`portrait|landscape|auto`), `language` (`en|vi`), `isFontSize` (`small|medium|large`).

## Hướng màn hình

Native là nơi **duy nhất** quyết định hướng, cho cả text overlay lẫn UI Dart.

| Tình huống | Overlay | Native gửi cho Dart |
|---|---|---|
| Dọc | dọc | không (Dart tự để dọc) |
| Ngang | theo máy nếu cầm ngang, còn lại đầu sang trái | khi đổi |
| Tự động | theo máy (không có dọc ngược) | khi đổi |
| Đang quay | khoá | không |

Dừng quay thì native gửi lại hướng hiện tại. Đổi cài đặt hướng bị khoá khi đang quay.
`landscapeLeft` = đầu máy sang trái.

## Mở rộng

- Thêm cài đặt: thêm trường trong `SetSys`; native đọc khoá mới. Khoá lạ được bỏ qua.
- Thêm lệnh hoặc sự kiện: thêm tên ở hai file contract. Dart bỏ qua sự kiện lạ.

## Cảnh báo tốc độ

Settings gửi kèm `speedAlert` (bool), `speedMax`, `speedMin` (int, theo `speedUnit`; 0 = không cảnh báo ngưỡng đó).
`speedAlertSmart` (bool): true thì native lọc cảnh báo lúc mới khởi hành và cảnh báo lặp.

Event `onSpeedAlert`: `{type: "max"|"min", speed, limit, unit: "kmh"|"mph", soundAlert}`.

## Chọn nhân tính toán

Method `startComputeTune`, `cancelComputeTune` (không tham số).
Event `onComputeTuneProgress`: `{state: "running"|"done"|"aborted"|"failed", percent, choice?, results?, reason?}`.
Dart đọc `dashcam.lane.compute.v1.choice` và `.os` để biết đã thiết lập hay chưa.

## Tạm dừng khi rời tab Home

`pausePreview`, `resumePreview` (không tham số, trả `null`). Đang quay thì native bỏ qua
`pausePreview`. `initializeCam` gọi lúc đang pause chỉ trả thông tin, không bật camera.
`startRecording` lúc đang pause thì native tự resume.

## File video

`startRecording {path}`: Dart đặt tên `<appName>_yyyyMMdd_HHmmss_mmm.mov` (iOS, QuickTime
fragmented, H.264 + AAC) hoặc `.mp4` (Android). Native ghi đúng vào đường dẫn đó.
