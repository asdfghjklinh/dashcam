# File: tools/convert_lane_model.py
"""
Chuyển model phân vùng đường (PyTorch, TwinLiteNet) sang Core ML.

Sinh HAI file vì ảnh ngang và ảnh đứng khác tỉ lệ (mạng tích chập hoàn toàn nên dùng chung trọng số):
    LaneNetLandscape.mlpackage   vào 640x360 (rộng x cao)
    LaneNetPortrait.mlpackage    vào 360x640
Mỗi file có hai đầu ra ảnh xám 8-bit:
    lane_mask  xác suất vạch kẻ đường (0..255)
    road_mask  xác suất mặt đường / drivable area (0..255): dùng tìm mép táp lô và giới hạn xa nhìn thấy

Chạy trên macOS:
    python3 convert_lane_model.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth \
        --both --sample ./anh_duong_ngang.jpg --sample-portrait ./anh_duong_dung.jpg

Kéo cả hai .mlpackage vào target Runner trong Xcode.

LƯU Ý - chưa được chạy thử, cần bạn kiểm tra:
  * import / tên lớp / thứ tự đầu ra của repo (mặc định TwinLiteNet: forward trả (drivable_area, lane_line), mỗi cái
    [1,2,H,W] logit). Nếu đảo thứ tự, dùng --road-index / --lane-index.
  * Tiền xử lý gốc: RGB, chia 255, không trừ mean/std.
  * Giấy phép TRỌNG SỐ: mã MIT không bảo chứng cho trọng số huấn luyện trên dữ liệu có điều khoản riêng.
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
    state = {k.replace("module.", "", 1): v for k, v in state.items()}
    net.load_state_dict(state)
    return net.eval()


class Heads(nn.Module):
    """Trả (lane*255, road*255): xác suất lớp 1 của mỗi nhánh, nhân 255 để xuất ảnh xám 8-bit."""

    def __init__(self, net: nn.Module, lane_index: int, road_index: int):
        super().__init__()
        self.net = net
        self.lane_index = lane_index
        self.road_index = road_index

    def forward(self, x):
        outs = self.net(x)
        lane = torch.softmax(outs[self.lane_index], dim=1)[:, 1:2] * 255.0
        road = torch.softmax(outs[self.road_index], dim=1)[:, 1:2] * 255.0
        return lane, road


def convert(net, lane_index, road_index, height, width, out_path, sample):
    wrapped = Heads(net, lane_index, road_index).eval()
    traced = torch.jit.trace(wrapped, torch.rand(1, 3, height, width))

    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=(1, 3, height, width),
                             scale=1.0 / 255.0, color_layout=ct.colorlayout.RGB)],
        outputs=[ct.ImageType(name="lane_mask", color_layout=ct.colorlayout.GRAYSCALE),
                 ct.ImageType(name="road_mask", color_layout=ct.colorlayout.GRAYSCALE)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS15,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.short_description = "Lane-line + drivable-area masks (0..255)"
    mlmodel.save(out_path)
    print("Đã lưu", out_path, f"(vào {width}x{height})")

    if sample:
        from PIL import Image
        img = Image.open(sample).convert("RGB").resize((width, height))
        pred = mlmodel.predict({"image": img})
        for name in ("lane_mask", "road_mask"):
            arr = np.array(pred[name])
            print(f"  {name}: {arr.shape} min/max {arr.min()}/{arr.max()} tỉ lệ>127 {(arr > 127).mean():.4f}")
            pred[name].save(out_path.replace(".mlpackage", f"_{name}.png"))
        print("  Mở các file *_lane_mask.png và *_road_mask.png: vạch kẻ phải sáng đúng chỗ,"
              " mặt đường sáng và KHÔNG gồm táp lô.")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--weights", required=True)
    ap.add_argument("--lane-index", type=int, default=1)
    ap.add_argument("--road-index", type=int, default=0)
    ap.add_argument("--both", action="store_true", help="sinh cả LaneNetLandscape và LaneNetPortrait")
    ap.add_argument("--height", type=int, default=360)
    ap.add_argument("--width", type=int, default=640)
    ap.add_argument("--out", default="LaneNetLandscape.mlpackage")
    ap.add_argument("--sample", help="ảnh đường NGANG để kiểm tra nhanh")
    ap.add_argument("--sample-portrait", help="ảnh đường ĐỨNG để kiểm tra nhanh")
    args = ap.parse_args()

    net = load_network(args.repo, args.weights)

    if args.both:
        convert(net, args.lane_index, args.road_index, 360, 640, "LaneNetLandscape.mlpackage", args.sample)
        convert(net, args.lane_index, args.road_index, 640, 360, "LaneNetPortrait.mlpackage", args.sample_portrait)
    else:
        convert(net, args.lane_index, args.road_index, args.height, args.width, args.out, args.sample)


if __name__ == "__main__":
    main()
