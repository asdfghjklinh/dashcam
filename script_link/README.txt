dashcam

cd script_link/

python3.9 -m venv .venv

source .venv/bin/activate


python3.9 convert_lane_model.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth

python3.9 convert_lane_model.py --verify LaneNetLandscape.mlpackage --sample ./anh_duong_ngang.jpg







python3.9 convert_lane_model_v1.py   --repo ./TwinLiteNet   --weights ./TwinLiteNet/pretrained/best.pth   --height 360 --width 640   --sample ./anh_duong.jpg

# convert cùng lúc 2 file dọc ngang
python3.9 convert_lane_model_v2.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth \
--both --sample ./anh_duong_ngang.jpg --sample-portrait ./anh_duong_dung.jpg

# convert file dọc
python3.9 convert_lane_model_v2.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth --out LaneNetPortrait.mlpackage --sample-portrait ./anh_duong_dung.jpg

# convert file ngang
python3.9 convert_lane_model_v2.py --repo ./TwinLiteNet --weights ./TwinLiteNet/pretrained/best.pth --out LaneNetLandscape.mlpackage --sample-portrait ./anh_duong_ngang.jpg

