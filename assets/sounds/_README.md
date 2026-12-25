1. ADAS_Sound_Pack_V1

cd path_to_this_folder/assets/sounds
python3 -m venv .
source bin/activate
python3 -m pip install numpy scipy
python3 ADAS_Sound_Pack_V1.py


Kết quả đầu ra
ADAS_SFX/
│
├── 01_distance_warning.wav
├── 02_cut_in_warning.wav
├── 03_lane_departure.wav
└── 04_overspeed_warning.wav


Thông số âm thanh:	

Thông số		Giá trị
Định dạng		WAV
Sample rate		48.000 Hz
Bit depth		16-bit PCM
Channel			Mono
Nguồn âm thanh	Digital synthesis
Bản quyền		Thiết kế âm thanh nguyên bản


2. ADAS_Sound_Pack_V2

cd path_to_this_folder/assets/sounds
python3 -m venv .
source bin/activate
python3 -m pip install numpy scipy soundfile
python3 ADAS_Sound_Pack_V2.py


