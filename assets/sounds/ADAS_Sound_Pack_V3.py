
import numpy as np
import soundfile as sf
import os

# =====================================================
# ADAS PREMIUM SOUND PACK V3
# Warm / Fast / Rhythmic / Automotive Warning
# 48kHz | 24-bit PCM | Mono
# =====================================================

SR = 48000
OUTPUT_DIR = "ADAS_Sound_Pack_V3"

os.makedirs(OUTPUT_DIR, exist_ok=True)


# -----------------------------------------------------
# AUDIO ENGINE
# -----------------------------------------------------

def make_pulse(
    freq=700,
    duration=0.10,
    volume=0.65,
    warmth=0.20,
    attack=0.008,
    release=0.018,
    second_freq=None
):
    n = int(SR * duration)
    t = np.arange(n) / SR

    # Fundamental tone
    signal = np.sin(2 * np.pi * freq * t)

    # Warm harmonic layer
    signal += warmth * np.sin(
        2 * np.pi * freq * 2 * t
    )

    signal += 0.07 * np.sin(
        2 * np.pi * freq * 3 * t
    )

    # Optional second frequency layer
    if second_freq is not None:
        signal += 0.20 * np.sin(
            2 * np.pi * second_freq * t
        )

    signal /= (1 + warmth + 0.07 +
               (0.20 if second_freq else 0))

    # Smooth attack/release
    env = np.ones(n)

    a = min(int(attack * SR), n // 2)
    r = min(int(release * SR), n // 2)

    if a > 0:
        env[:a] = np.sin(
            np.linspace(0, np.pi / 2, a)
        ) ** 2

    if r > 0:
        env[-r:] = np.cos(
            np.linspace(0, np.pi / 2, r)
        ) ** 2

    return signal * env * volume


def silence(duration):
    return np.zeros(int(SR * duration))


def build_pattern(pattern):
    """
    pattern = [
        (frequency, duration, gap, volume, second_frequency),
        ...
    ]
    """

    result = []

    for freq, duration, gap, volume, second_freq in pattern:

        result.append(
            make_pulse(
                freq=freq,
                duration=duration,
                volume=volume,
                second_freq=second_freq
            )
        )

        result.append(silence(gap))

    return np.concatenate(result)


def save_wav(filename, audio):

    audio = np.asarray(audio, dtype=np.float64)

    # DC removal
    audio -= np.mean(audio)

    # Conservative peak control
    peak = np.max(np.abs(audio))

    if peak > 0:
        audio *= min(1.0, 0.75 / peak)

    path = os.path.join(OUTPUT_DIR, filename)

    sf.write(
        path,
        audio,
        SR,
        subtype="PCM_24"
    )

    print(
        f"Created: {path} | "
        f"Duration: {len(audio)/SR:.2f}s"
    )


# =====================================================
# 01. DISTANCE WARNING
# WARM URGENT PULSE
#
# Four rapid, evenly spaced pulses.
# Stable pitch, warm mid-frequency character.
# No descending notes.
# =====================================================

def distance_warning():

    pattern = [
        (700, 0.105, 0.065, 0.75, 850),
        (700, 0.105, 0.065, 0.75, 850),
        (700, 0.105, 0.065, 0.75, 850),
        (700, 0.105, 0.065, 0.75, 850),
    ]

    return build_pattern(pattern)


# =====================================================
# 02. CUT-IN WARNING
# SHARP DYNAMIC ALERT
#
# Two compact pairs.
# Bright but controlled midrange.
# =====================================================

def cut_in_warning():

    pattern = [
        (960, 0.085, 0.055, 0.70, 1180),
        (960, 0.085, 0.140, 0.70, 1180),

        (960, 0.085, 0.055, 0.70, 1180),
        (960, 0.085, 0.055, 0.70, 1180),
    ]

    return build_pattern(pattern)


# =====================================================
# 03. LANE DEPARTURE WARNING
# FIRM ALTERNATING ALERT
#
# Alternating midrange pitches.
# Clear and distinctive rhythm.
# =====================================================

def lane_warning():

    pattern = [
        (680, 0.12, 0.075, 0.70, 850),
        (850, 0.12, 0.075, 0.70, 1050),
        (680, 0.12, 0.075, 0.70, 850),
        (850, 0.12, 0.075, 0.70, 1050),
    ]

    return build_pattern(pattern)


# =====================================================
# 04. OVERSPEED WARNING
# CONTROLLED RHYTHMIC ALERT
#
# Warm, stable, repetitive reminder.
# Slower than distance warning.
# =====================================================

def overspeed_warning():

    pattern = [
        (780, 0.11, 0.17, 0.58, 940),
        (780, 0.11, 0.17, 0.58, 940),
        (780, 0.11, 0.17, 0.58, 940),
    ]

    return build_pattern(pattern)


# =====================================================
# EXPORT
# =====================================================

sounds = {
    "01_Distance_Warm_Urgent.wav":
        distance_warning(),

    "02_CutIn_Sharp_Dynamic.wav":
        cut_in_warning(),

    "03_Lane_Firm_Alternating.wav":
        lane_warning(),

    "04_Overspeed_Controlled_Rhythm.wav":
        overspeed_warning()
}

for filename, audio in sounds.items():
    save_wav(filename, audio)


print("\n======================================")
print("ADAS PREMIUM SOUND PACK V3 COMPLETED")
print("48 kHz / 24-bit PCM / Mono")
print("======================================")
