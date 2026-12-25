
import numpy as np
from scipy.io.wavfile import write
import os

# ==========================================
# ADAS PREMIUM SOUND EFFECT GENERATOR
# Original automotive warning sound collection
# ==========================================

SAMPLE_RATE = 48000
OUTPUT_DIR = "ADAS_Sound_Pack_V1" 

os.makedirs(OUTPUT_DIR, exist_ok=True)


def generate_tone(freq, duration, volume=0.5,
                  waveform="sine", fade=0.015):
    """Generate a tone with smooth attack and release."""

    t = np.linspace(
        0, duration,
        int(SAMPLE_RATE * duration),
        endpoint=False
    )

    if waveform == "sine":
        signal = np.sin(2 * np.pi * freq * t)

    elif waveform == "triangle":
        signal = 2 * np.abs(
            2 * ((freq * t) % 1) - 1
        ) - 1

    elif waveform == "soft":
        signal = (
            np.sin(2 * np.pi * freq * t)
            + 0.15 * np.sin(2 * np.pi * freq * 2 * t)
        ) / 1.15

    else:
        signal = np.sin(2 * np.pi * freq * t)

    # Smooth attack and release envelope
    envelope = np.ones_like(t)

    fade_samples = min(
        int(fade * SAMPLE_RATE),
        len(t) // 2
    )

    if fade_samples > 0:
        envelope[:fade_samples] = np.linspace(
            0, 1, fade_samples
        )

        envelope[-fade_samples:] = np.linspace(
            1, 0, fade_samples
        )

    return signal * envelope * volume


def silence(duration):
    return np.zeros(int(SAMPLE_RATE * duration))


def save_audio(filename, audio):
    """Normalize and save 16-bit PCM WAV."""

    audio = np.asarray(audio, dtype=np.float64)

    peak = np.max(np.abs(audio))

    if peak > 0:
        audio = audio / peak * 0.65

    audio_int16 = np.int16(
        audio * 32767
    )

    path = os.path.join(OUTPUT_DIR, filename)

    write(path, SAMPLE_RATE, audio_int16)

    print(f"Created: {path}")


# ==========================================
# 01. FORWARD DISTANCE WARNING
# Three descending warning pulses
# ==========================================

def create_distance_warning():

    sound = []

    pattern = [
        (1050, 0.12),
        (850, 0.12),
        (680, 0.20)
    ]

    for freq, duration in pattern:

        sound.append(
            generate_tone(
                freq,
                duration,
                volume=0.55,
                waveform="soft"
            )
        )

        sound.append(silence(0.09))

    return np.concatenate(sound)


# ==========================================
# 02. CUT-IN VEHICLE WARNING
# Two rising alert chirps
# ==========================================

def create_cut_in_warning():

    sound = []

    sound.append(
        generate_tone(
            920, 0.10,
            volume=0.5,
            waveform="sine"
        )
    )

    sound.append(silence(0.045))

    sound.append(
        generate_tone(
            1380, 0.16,
            volume=0.55,
            waveform="soft"
        )
    )

    sound.append(silence(0.07))

    sound.append(
        generate_tone(
            1380, 0.09,
            volume=0.4,
            waveform="sine"
        )
    )

    return np.concatenate(sound)


# ==========================================
# 03. LANE DEPARTURE WARNING
# Alternating two-tone pattern
# ==========================================

def create_lane_warning():

    sound = []

    for i in range(3):

        freq = 780 if i % 2 == 0 else 1050

        sound.append(
            generate_tone(
                freq,
                0.13,
                volume=0.45,
                waveform="triangle"
            )
        )

        sound.append(silence(0.08))

    return np.concatenate(sound)


# ==========================================
# 04. OVERSPEED WARNING
# Repeated rhythmic alert
# ==========================================

def create_overspeed_warning():

    sound = []

    for i in range(4):

        sound.append(
            generate_tone(
                1150,
                0.09,
                volume=0.4,
                waveform="soft"
            )
        )

        sound.append(silence(0.11))

    return np.concatenate(sound)


# ==========================================
# EXPORT ALL AUDIO FILES
# ==========================================

sounds = {
    "01_distance_warning.wav":
        create_distance_warning(),

    "02_cut_in_warning.wav":
        create_cut_in_warning(),

    "03_lane_departure.wav":
        create_lane_warning(),

    "04_overspeed_warning.wav":
        create_overspeed_warning()
}

for filename, audio in sounds.items():
    save_audio(filename, audio)

print("\n================================")
print("ALL 4 ADAS SFX GENERATED!")
print("Format: WAV / 48kHz / 16-bit")
print("================================")
