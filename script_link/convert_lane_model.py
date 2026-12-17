# File: tools/convert_lane_model.py
"""
Chuyển model phân vùng đường (PyTorch, TwinLiteNet) sang Core ML.

Sinh MỘT file hướng ngang (ảnh đứng dùng vùng chữ nhật 16:9 do CV đề xuất, cắt rồi đưa vào cùng model này):
    LaneNetLandscape.mlpackage   vào 640x360 (rộng x cao)
Hai đầu ra ảnh xám 8-bit:
    lane_mask  xác suất vạch kẻ đường (0..255)
    road_mask  xác suất mặt đường / drivable area (0..255): dùng tìm mép táp lô và giới hạn xa nhìn thấy

BƯỚC 1 - chuyển đổi (không chạy dự đoán, nên không bị sập vì lỗi của macOS khi chạy thử):
    python3.9 convert_lane_model.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth

BƯỚC 2 - kiểm tra file (chạy riêng bằng CPU, trong tiến trình con; sập cũng không ảnh hưởng bước 1):
    python3.9 convert_lane_model.py --verify LaneNetLandscape.mlpackage --sample ./anh_duong_ngang.jpg
  (hoặc thêm --sample vào bước 1 để tự kiểm tra sau khi lưu file)

Nếu bước 2 báo lỗi, thử lại bước 1 với --precision fp32 để biết lỗi do FLOAT16 hay không
(fp32 chỉ để chẩn đoán: Neural Engine chỉ chạy FLOAT16).

LƯU Ý - chưa được chạy thử trên máy mình, cần bạn kiểm tra:
  * import / tên lớp / thứ tự đầu ra của repo (mặc định TwinLiteNet: forward trả (drivable_area, lane_line), mỗi cái
    [1,2,H,W] logit). Nếu đảo thứ tự, dùng --road-index / --lane-index.
  * Tiền xử lý gốc: RGB, chia 255, không trừ mean/std.
  * Giấy phép TRỌNG SỐ: mã MIT không bảo chứng cho trọng số huấn luyện trên dữ liệu có điều khoản riêng.
"""
import argparse
import importlib
import subprocess
import sys


def load_network(repo: str, weights: str):
    import torch
    sys.path.insert(0, repo)
    module = importlib.import_module("model.TwinLite")      # sửa nếu dùng kiến trúc khác
    net = module.TwinLiteNet()
    state = torch.load(weights, map_location="cpu")
    state = {k.replace("module.", "", 1): v for k, v in state.items()}
    net.load_state_dict(state)
    return net.eval()


def build_heads(net, lane_index, road_index):
    import torch
    import torch.nn as nn

    class Heads(nn.Module):
        """Trả (lane*255, road*255): xác suất lớp 1 của mỗi nhánh, nhân 255 để xuất ảnh xám 8-bit."""

        def __init__(self):
            super().__init__()
            self.net = net

        def forward(self, x):
            outs = self.net(x)
            lane = torch.softmax(outs[lane_index], dim=1)[:, 1:2] * 255.0
            road = torch.softmax(outs[road_index], dim=1)[:, 1:2] * 255.0
            return lane, road

    return Heads().eval()


def convert(net, lane_index, road_index, height, width, out_path, precision):
    import torch
    import coremltools as ct

    traced = torch.jit.trace(build_heads(net, lane_index, road_index), torch.rand(1, 3, height, width))
    prec = ct.precision.FLOAT16 if precision == "fp16" else ct.precision.FLOAT32

    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=(1, 3, height, width),
                             scale=1.0 / 255.0, color_layout=ct.colorlayout.RGB)],
        outputs=[ct.ImageType(name="lane_mask", color_layout=ct.colorlayout.GRAYSCALE),
                 ct.ImageType(name="road_mask", color_layout=ct.colorlayout.GRAYSCALE)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS16,
        compute_precision=prec,
    )
    mlmodel.short_description = "Lane-line + drivable-area masks (0..255)"
    mlmodel.save(out_path)
    print(f"Đã lưu {out_path} (vào {width}x{height}, {precision})", flush=True)


def verify(path, sample):
    """Chạy thử bằng CPU (tránh đường GPU/MPSGraph của macOS vốn đang lỗi)."""
    import numpy as np
    import coremltools as ct
    from PIL import Image

    model = ct.models.MLModel(path, compute_units=ct.ComputeUnit.CPU_ONLY)
    spec_in = model.get_spec().description.input[0].type.imageType
    width, height = spec_in.width, spec_in.height

    img = Image.open(sample).convert("RGB").resize((width, height))
    pred = model.predict({"image": img})
    print(f"Kiểm tra {path} (vào {width}x{height}):")
    for name in ("lane_mask", "road_mask"):
        arr = np.array(pred[name])
        print(f"  {name}: {arr.shape} min/max {arr.min()}/{arr.max()} tỉ lệ>127 {(arr > 127).mean():.4f}")
        pred[name].save(path.replace(".mlpackage", f"_{name}.png"))
    print("  Mở các file *_lane_mask.png và *_road_mask.png: vạch kẻ phải sáng đúng chỗ,"
          " mặt đường sáng và KHÔNG gồm táp lô.")


def verify_in_subprocess(path, sample):
    """Tiến trình con: nếu macOS làm sập (Abort trap) thì chỉ tiến trình con chết."""
    code = subprocess.call([sys.executable, __file__, "--verify", path, "--sample", sample])
    if code != 0:
        print(f"!! Kiểm tra {path} thất bại (mã {code}). File .mlpackage vẫn đã được lưu; "
              f"xem hướng dẫn trong đầu file này.", flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo")
    ap.add_argument("--weights")
    ap.add_argument("--lane-index", type=int, default=1)
    ap.add_argument("--road-index", type=int, default=0)
    ap.add_argument("--precision", choices=["fp16", "fp32"], default="fp16")
    ap.add_argument("--height", type=int, default=360)
    ap.add_argument("--width", type=int, default=640)
    ap.add_argument("--out", default="LaneNetLandscape.mlpackage")
    ap.add_argument("--sample", help="ảnh đường NGANG (hoặc ảnh cho --verify)")
    ap.add_argument("--verify", metavar="MLPACKAGE", help="chỉ kiểm tra một file đã chuyển, bằng CPU")
    args = ap.parse_args()

    if args.verify:
        if not args.sample:
            ap.error("--verify cần --sample")
        verify(args.verify, args.sample)
        return

    if not args.repo or not args.weights:
        ap.error("cần --repo và --weights")

    net = load_network(args.repo, args.weights)

    jobs = [(args.out, args.height, args.width, args.sample)]

    # Chuyển và lưu TẤT CẢ trước, rồi mới kiểm tra
    for out, h, w, _ in jobs:
        convert(net, args.lane_index, args.road_index, h, w, out, args.precision)

    for out, _, _, sample in jobs:
        if sample:
            verify_in_subprocess(out, sample)


if __name__ == "__main__":
    main()
