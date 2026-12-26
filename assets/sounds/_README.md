1. ADAS_Sound_Pack_V1

cd path_to_this_folder/assets/sounds
python3 -m venv .
source bin/activate
python3 -m pip install numpy scipy
python3 V1_ADAS_Sound_Pack.py


Kết quả đầu ra
ADAS_SFX/
│
├── V1_01_distance_warning.wav
├── V1_02_cut_in_warning.wav
├── V1_03_lane_departure.wav
└── V1_04_overspeed_warning.wav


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
python3 V2_ADAS_Sound_Pack.py

python3 V3_ADAS_Sound_Pack.py


