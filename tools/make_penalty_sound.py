"""Makes apps/lua/hlh_banners/penalty.wav: the app's penalty alarm (1.6.1, chosen by the owner), «short alarm» by yd on OpenGameArt
(https://opengameart.org/content/short-alarm), pitched down about 3 semitones, licensed CC0 (free for commercial use, no attribution required).
Until 1.6 this script synthesised a siren; the owner did not like it.
Run: python3 tools/make_penalty_sound.py <path to alarm_0.ogg downloaded from that page>   (needs ffmpeg)"""
import os
import subprocess
import sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "apps", "lua", "hlh_banners", "penalty.wav")
# pitched down (x0.84: lower and a little slower), the first 1.5 s with a 0.2 s fade, as loud as the old siren (-12 LUFS target, peaks under -1 dBFS),
# mono 22 050 Hz 16-bit like radio.wav
FILTER = "asetrate=44100*0.84,aresample=44100,atrim=0:1.5,afade=t=in:d=0.02,afade=t=out:st=1.30:d=0.2,loudnorm=I=-12:TP=-1:LRA=11,aresample=22050"

if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else sys.exit(__doc__)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-af", FILTER, "-ac", "1", "-c:a", "pcm_s16le", OUT], check=True)
    print("wrote", OUT)
