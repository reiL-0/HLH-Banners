"""Makes apps/lua/hlh_banners/penalty.wav: the app's own penalty siren (a rotating-beacon "whoop": three rising sweeps), synthesised here so it is ours to ship.
Run: python3 tools/make_penalty_sound.py"""
import math
import os
import struct
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "apps", "lua", "hlh_banners", "penalty.wav")


def samples():
    out, phase = [], 0.0
    for sweep in range(3):
        n = int(0.34 * RATE)
        for i in range(n):
            t = i / n
            f = 520 + 900 * t ** 0.7   # 520 -> 1420 Hz, fast at first
            phase += 2 * math.pi * f / RATE
            s = math.sin(phase) + 0.35 * math.sin(3 * phase) + 0.15 * math.sin(5 * phase)   # a little edge, like a horn
            env = min(1.0, i / (0.02 * RATE)) * min(1.0, (n - i) / (0.04 * RATE))
            out.append(0.55 * s / 1.5 * env)
        out += [0.0] * int(0.06 * RATE)
    return out


if __name__ == "__main__":
    with wave.open(OUT, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples()))
    print(OUT)
