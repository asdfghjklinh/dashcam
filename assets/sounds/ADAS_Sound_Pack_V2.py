
import numpy as np
import soundfile as sf
import os

# =====================================================
# ADAS PREMIUM SOUND PACK V2
# Original Luxury Automotive Sonic Identity
# 48kHz / 24-bit PCM / Mono
# =====================================================

SR = 48000
OUT = "ADAS_Sound_Pack_V2"

os.makedirs(OUT, exist_ok=True)

# -----------------------------------------------------
# CORE SYNTHESIS ENGINE
# -----------------------------------------------------

def envelope(n, attack=0.012, release=0.045):
    """Smooth amplitude envelope."""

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

    return env


def premium_tone(
    f_start,
    f_end=None,
    duration=0.2,
    volume=0.3,
    attack=0.012,
    release=0.045,
    harmonics=(1.0, 0.18, 0.05),
    vibrato=0
):
    """
    Multi-harmonic premium synthesized tone.
    Supports smooth frequency transitions.
    """

    n = int(SR * duration)
    t = np.arange(n) / SR

    if f_end is None:
        f_end = f_start

    # Frequency glide
    freq = np.linspace(f_start, f_end, n)

    # Optional subtle vibrato
    if vibrato > 0:
        freq += vibrato * np.sin(2 * np.pi * 4 * t)

    # Continuous phase integration
    phase = 2 * np.pi * np.cumsum(freq) / SR

    signal = np.zeros(n)

    for harmonic, amplitude in enumerate(
        harmonics, start=1
    ):
        signal += amplitude * np.sin(
            harmonic * phase
        )

    # Normalize harmonic structure
    signal /= max(sum(harmonics), 1e-9)

    # Smooth envelope
    signal *= envelope(
        n,
        attack=attack,
        release=release
    )

    return signal * volume


def silence(duration):
    return np.zeros(int(SR * duration))


def combine(*parts):
    return np.concatenate(parts)


def subtle_room(audio, amount=0.10):
    """
    Very subtle synthetic room reflections.
    Keeps the warning sound centered and mono.
    """

    result = audio.copy()

    reflections = [
        (0.028, 0.12),
        (0.047, 0.07),
    ]

    for delay, gain in reflections:
        samples = int(delay * SR)

        result[samples:] += (
            audio[:-samples] * gain * amount
        )

    return result


def save_audio(filename, audio):
    """Export floating-point synthesis as 24-bit PCM."""

    audio = np.asarray(audio, dtype=np.float64)

    # Remove DC offset
    audio -= np.mean(audio)

    # Soft peak limiting
    peak = np.max(np.abs(audio))

    if peak > 0:
        audio *= 0.70 / peak

    path = os.path.join(OUT, filename)

    sf.write(
        path,
        audio,
        SR,
        subtype="PCM_24"
    )

    print("Created:", path)
    print("Duration:", round(len(audio) / SR, 3), "sec")


# =====================================================
# 01. DISTANCE WARNING
# DEEP PULSE
# Strong, warm, multi-layered warning identity
# =====================================================

def create_distance_alert():

    parts = []

    pulse_settings = [
        (560, 490, 0.16),
        (520, 450, 0.16),
        (480, 410, 0.20)
    ]

    for f1, f2, duration in pulse_settings:

        # Main warm harmonic layer
        body = premium_tone(
            f1, f2,
            duration=duration,
            volume=0.8,
            attack=0.008,
            release=0.04,
            harmonics=(1.0, 0.25, 0.08)
        )

        # Upper harmonic detail
        detail = premium_tone(
            f1 * 2.0,
            f2 * 2.0,
            duration=duration,
            volume=0.17,
            harmonics=(1.0, 0.08)
        )

        parts.append(body + detail)
        parts.append(silence(0.10))

    audio = combine(*parts)

    return subtle_room(audio, 0.08)


# =====================================================
# 02. CUT-IN WARNING
# CRYSTAL SWEEP
# Fast, sophisticated, bright transient
# =====================================================

def create_cut_in_alert():

    # Rising frequency sweep
    sweep = premium_tone(
        720, 1450,
        duration=0.19,
        volume=0.8,
        attack=0.006,
        release=0.05,
        harmonics=(1.0, 0.20, 0.04)
    )

    gap = silence(0.045)

    # Crystal-like upper tone
    crystal = premium_tone(
        1520, 1250,
        duration=0.13,
        volume=0.40,
        attack=0.004,
        release=0.055,
        harmonics=(1.0, 0.12)
    )

    # Short closing signature
    finish = premium_tone(
        1050,
        1050,
        duration=0.08,
        volume=0.35,
        harmonics=(1.0, 0.15)
    )

    audio = combine(
        sweep,
        gap,
        crystal,
        silence(0.035),
        finish
    )

    return subtle_room(audio, 0.06)


# =====================================================
# 03. LANE DEPARTURE WARNING
# DUAL HARMONIC
# Two contrasting tones with refined timbre
# =====================================================

def create_lane_alert():

    parts = []

    sequence = [
        (690, 960),
        (960, 690),
        (690, 960)
    ]

    for low, high in sequence:

        # Main tone
        main = premium_tone(
            low,
            duration=0.14,
            volume=0.65,
            attack=0.015,
            release=0.05,
            harmonics=(1.0, 0.22, 0.04)
        )

        # Complementary harmonic
        upper = premium_tone(
            high,
            duration=0.14,
            volume=0.23,
            attack=0.015,
            release=0.05,
            harmonics=(1.0, 0.12)
        )

        parts.append(main + upper)
        parts.append(silence(0.075))

    audio = combine(*parts)

    return subtle_room(audio, 0.08)


# =====================================================
# 04. OVERSPEED WARNING
# SOFT PULSE
# Warm, controlled, less fatiguing alert
# =====================================================

def create_speed_alert():

    parts = []

    for i in range(3):

        # Warm main layer
        body = premium_tone(
            880,
            840,
            duration=0.12,
            volume=0.65,
            attack=0.02,
            release=0.06,
            harmonics=(1.0, 0.16, 0.03)
        )

        # Soft upper layer
        shimmer = premium_tone(
            1320,
            1290,
            duration=0.12,
            volume=0.15,
            attack=0.02,
            release=0.06,
            harmonics=(1.0, 0.08)
        )

        parts.append(body + shimmer)
        parts.append(silence(0.15))

    audio = combine(*parts)

    return subtle_room(audio, 0.07)


# =====================================================
# EXPORT SOUND COLLECTION
# =====================================================

sound_pack = {
    "01_Distance_Deep_Pulse.wav":
        create_distance_alert(),

    "02_CutIn_Crystal_Sweep.wav":
        create_cut_in_alert(),

    "03_Lane_Dual_Harmonic.wav":
        create_lane_alert(),

    "04_Speed_Soft_Pulse.wav":
        create_speed_alert()
}

for filename, audio in sound_pack.items():
    save_audio(filename, audio)

print("\n========================================")
print("ADAS PREMIUM SOUND PACK V2 COMPLETED")
print("48 kHz | 24-bit PCM | Mono")
print("========================================")
