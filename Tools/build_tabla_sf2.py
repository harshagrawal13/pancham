#!/usr/bin/env python3
"""Build tabla.sf2, the thekas' strokes, from mmiron's CC0 tabla bols (Freesound pack 8162).

The lossless copies come from Sonic Pi's sample set. All the strokes are one player on one pair of drums, with
the dayan at C#4. Each take gets its own key, listed in `Pancham/Audio/TablaTheka.swift`. The dayan takes are
corrected to exactly C#4, so that the app can tune them to any Sa.
"""
import array, hashlib, math, os, subprocess, sys, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_vsco_sf2 import CACHE, build_sf2

RAW = "https://raw.githubusercontent.com/sonic-pi-net/sonic-pi/99d0d887cb5fc4b6f9fd620ca329780831b43113/etc/samples/"
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "Pancham", "Resources", "Sounds", "tabla.sf2")
RATE = 44100
SA2 = 554.37            # C#5: the partial a Tin rings on, an octave above Sa

# key, file, that partial as recorded (None: bayan, left alone), loudness (RMS of the first 250 ms), SHA-256.
# The pack calls the three ringing Tin takes "tas".
TAKES = [
    (24, "tabla_ghe2.flac", None,  0.12, "02fbfe4919aa6bb7540a69e9b233e8238447182922efd7c78fbf38075bf89f28"),
    (25, "tabla_ghe3.flac", None,  0.12, "53d300a9fbcdeb50a093323a78219ae8b43fb690aa1a149117be02211d6ad3fd"),
    (26, "tabla_ghe7.flac", None,  0.12, "d9eb69040c81347aca84abdb311c1dda0e36dc57457e981493fa057942bfa3d9"),
    (27, "tabla_ke1.flac",  None,  0.12, "1d6742207c77d6bba5a1ef83cf9642f056fac79384612abad669ec0c18c91b3b"),
    (28, "tabla_ke2.flac",  None,  0.12, "0fcbede2a4c19a136f20820cfb6ab9d13a112fc55e54f0653a551e9e65dfcca4"),
    (29, "tabla_ke3.flac",  None,  0.12, "bd6b009e2759a38cea185deac3f47e7f870940256550afe4f0bb849133b7f5a0"),
    (30, "tabla_na.flac",   557.5, 0.11, "2cf51e38f5173d582d751c4333e5b658f02c01944a5b0d648ef83949edc92563"),
    (32, "tabla_tas1.flac", 554.4, 0.11, "df730eddd8400d3163655033454cc223bda9c2a1c6b2d6068531f7cbf12b47b2"),
    (33, "tabla_tas2.flac", 560.0, 0.11, "ef40d32d60bb9759604de2b636014fa030242047073ebca5e887e7e160c685ff"),
    (34, "tabla_tas3.flac", 559.4, 0.11, "a08af469a983cb7300ea1bbe848732f3dbd44e9a3a26e993aefb7070dd860e2c"),
]


def fetch(name, sha):
    path = os.path.join(CACHE, name)
    if not os.path.exists(path):
        with urllib.request.urlopen(RAW + name) as r, open(path, "wb") as f:
            f.write(r.read())
    with open(path, "rb") as f:
        if hashlib.sha256(f.read()).hexdigest() != sha:
            sys.exit(f"{path} is not the expected recording")
    return path


def decode(path, partial):
    """Mono float samples, resampled so that `partial` lands on SA2."""
    speed = SA2 / partial if partial else 1
    pcm = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", path, "-ac", "1",
        "-af", f"aresample={RATE},asetrate={RATE * speed:.0f},aresample={RATE}",
        "-f", "f32le", "-"])
    return array.array("f", pcm)


def shape(x, rms, seconds=2.2, fade=0.35):
    """Start on the attack, so that the stroke lands on the beat; fade the tail; set the loudness."""
    peak = max(map(abs, x))
    onset = next(i for i, v in enumerate(x) if abs(v) > 0.2 * peak)
    x = x[max(0, onset - RATE // 2000):][:int(seconds * RATE)]
    for i in range(RATE // 1000):
        x[i] *= i / (RATE // 1000)
    n = min(int(fade * RATE), len(x) // 2)
    for i in range(n):
        x[len(x) - n + i] *= 0.5 * (1 + math.cos(math.pi * (i + 1) / n))
    body = x[:RATE // 4]
    gain = min(rms / math.sqrt(sum(v * v for v in body) / len(body)), 0.97 / max(map(abs, x)))
    return array.array("h", (int(v * gain * 32767) for v in x)).tobytes()


def main():
    regions = [dict(name=name[6:-5], pcm=shape(decode(fetch(name, sha), partial), rms),
                    rate=RATE, root=key, lokey=key, hikey=key)
               for key, name, partial, rms, sha in TAKES]
    with open(OUT, "wb") as f:
        f.write(build_sf2("Tabla", regions, attack_s=0.001, release_s=0.15))
    print(f"wrote {OUT} ({os.path.getsize(OUT) / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
