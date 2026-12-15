# File: tools/convert_lane_model.py
"""
Chuyển model phân vùng vạch kẻ đường (PyTorch) sang Core ML: LaneNet.mlpackage

Chạy trên macOS (coremltools cần macOS để kiểm tra dự đoán):
    pip install torch coremltools pillow numpy
    python tools/convert_lane_model.py --repo /path/to/TwinLiteNet --weights /path/to/best.pth \
        --height 360 --width 640 --sample some_road.jpg

Sau đó kéo LaneNet.mlpackage vào target Runner trong Xcode (Xcode tự biên dịch thành LaneNet.mlmodelc).
Swift (LaneModelDetector) tự đọc kích thước vào / tên đầu ra từ model, không cần sửa code.

LƯU Ý - chưa được chạy thử, cần bạn kiểm tra:
  * Đường dẫn import / tên lớp / chỉ số đầu ra của repo (mặc định giả định TwinLiteNet: `model.TwinLite.TwinLiteNet`,
    forward trả (drivable_area, lane_line), mỗi cái [1,2,H,W] logit). Nếu khác, sửa `load_network` và `--lane-index`.
  * Tiền xử lý của repo gốc (demo.py): RGB, chia 255, không trừ mean/std. Nếu khác, sửa `scale/bias` ở ImageType.
  * Giấy phép TRỌNG SỐ: mã nguồn MIT không bảo chứng cho trọng số huấn luyện trên dữ liệu có điều khoản riêng.
"""
import argparse
import importlib
import sys

import numpy as np
import torch
import torch.nn as nn
import coremltools as ct


def load_network(repo: str, weights: str) -> nn.Module:
    sys.path.insert(0, repo)
    module = importlib.import_module("model.TwinLite")      # sửa nếu dùng kiến trúc khác
    net = module.TwinLiteNet()
    state = torch.load(weights, map_location="cpu")
    state = {k.replace("module.", "", 1): v for k, v in state.items()}   # trọng số lưu từ DataParallel
    net.load_state_dict(state)
    return net.eval()


class LaneProbability(nn.Module):
    """Chỉ giữ nhánh vạch kẻ, đổi logit 2 lớp thành xác suất vạch (0..255) -> xuất ra ảnh xám 8-bit."""

    def __init__(self, net: nn.Module, lane_index: int):
        super().__init__()
        self.net = net
        self.lane_index = lane_index

    def forward(self, x):
        outs = self.net(x)
        lane_logits = outs[self.lane_index]                  # [1, 2, H, W]
        prob = torch.softmax(lane_logits, dim=1)[:, 1:2]     # [1, 1, H, W]
        return prob * 255.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--weights", required=True)
    ap.add_argument("--height", type=int, default=360)
    ap.add_argument("--width", type=int, default=640)
    ap.add_argument("--lane-index", type=int, default=1)
    ap.add_argument("--out", default="LaneNet.mlpackage")
    ap.add_argument("--sample", help="ảnh đường để kiểm tra nhanh (tuỳ chọn)")
    args = ap.parse_args()

    net = load_network(args.repo, args.weights)
    wrapped = LaneProbability(net, args.lane_index).eval()

    example = torch.rand(1, 3, args.height, args.width)
    traced = torch.jit.trace(wrapped, example)

    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image",
                             shape=(1, 3, args.height, args.width),
                             scale=1.0 / 255.0,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.ImageType(name="lane_mask", color_layout=ct.colorlayout.GRAYSCALE)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS16,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.short_description = "Lane-line probability mask (0..255)"
    mlmodel.save(args.out)
    print("Đã lưu", args.out)

    if args.sample:
        from PIL import Image
        img = Image.open(args.sample).convert("RGB").resize((args.width, args.height))
        out = mlmodel.predict({"image": img})["lane_mask"]
        arr = np.array(out)
        print("mask:", arr.shape, "min/max:", arr.min(), arr.max(),
              "tỉ lệ >127: %.4f" % float((arr > 127).mean()))
        out.save("lane_mask_preview.png")
        print("Đã ghi lane_mask_preview.png - mở ra xem vạch kẻ có sáng đúng chỗ không")


if __name__ == "__main__":
    main()
