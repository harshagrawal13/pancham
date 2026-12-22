#!/usr/bin/env python3
"""Builds the seamless tanpura loops in Pancham/Resources/Sounds (see tanpura-LICENSE.txt).

Needs numpy, ffmpeg, clang and afconvert. Six cycles of a real tanpura (Pa Sa Sa low-Sa, Sa = C#3)
become two instruments side by side, with simulated strings filling in the low body and a short room.
The Ma and Ni versions swap the first string for a simulated one.

Each file holds PAD seconds of the loop's own end before it and of its start after it, so the app can
cut a loop of exactly LOOP seconds from the middle whatever the codec does at the file's ends.
"""
import hashlib
import subprocess
import sys
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

SOURCE = "https://cdn.freesound.org/previews/153/153262_1859932-hq.mp3"
SHA256 = "9ad0b807cfcc9c0f78adc9864aa8b2bd5c530067b351ab3c02e939f39356b82a"
LEVEL = 0.09                       # RMS, about as loud as the drone these replaced

SR = 44100
PAD = 0.5
LOOP = 21.92                       # six cycles of the recording
START = 62.0                       # where they begin in it
CYCLE = LOOP / 6
SA = 440 * 2 ** ((49 - 69) / 12)   # C#3
PA_PLUCKS = [62.94, 66.79, 70.25, 73.9, 77.42, 81.19]
FIRST = {"pa": -5, "ma": -7, "ni": -1}
ROOTS = {49: 0, 55: 6}             # MIDI note of Sa -> semitones up from the recording
N = int(LOOP * SR)
HERE = Path(__file__).resolve().parent


def rms(x):
    return np.sqrt((x ** 2).mean())


def shape(x, gain):
    """Filters a loop by gain(f). Circular, so the loop stays seamless."""
    f = np.fft.rfftfreq(len(x), 1 / SR)
    return np.fft.irfft(np.fft.rfft(x, axis=0) * gain(f)[:, None], len(x), axis=0)


def highpass(f, fc=55, order=8):
    return 1 / np.sqrt(1 + (fc / np.maximum(f, 1e-3)) ** order)


def bell(f, fc, q, db):
    return 1 + (10 ** (db / 20) - 1) / (1 + (q * (f / fc - fc / np.maximum(f, 1e-3))) ** 2)


def close_loop(x, n):
    """n samples whose start is crossfaded with what follows them."""
    xf = int(.5 * SR)
    t = np.linspace(0, np.pi / 2, xf)[:, None]
    out = x[:n].copy()
    out[:xf] = out[:xf] * np.sin(t) + x[n:n + xf] * np.cos(t)
    return out


def recording():
    path = HERE / "cache" / "tanpura_153262.mp3"
    if not path.exists():
        path.parent.mkdir(exist_ok=True)
        urllib.request.urlretrieve(SOURCE, path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        sys.exit(f"{path} is not the expected recording")
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, "<f4").reshape(-1, 2).astype(float)


def take(rec, cents=0.0, delay=0.0):
    at = np.arange(N + int(.5 * SR)) * 2 ** (cents / 1200) + START * SR
    x = np.stack([np.interp(at, np.arange(len(rec)), rec[:, c]) for c in (0, 1)], 1)
    return np.roll(close_loop(x, N), int(delay * SR), 0)


def side_by_side(rec):
    def tone(f):
        return highpass(f) * bell(f, 150, 1, 4) * bell(f, 300, 1, 2) * bell(f, 5500, 1.2, -2)

    def place(x, pan):
        mid, side = x.mean(1), (x[:, 0] - x[:, 1]) * .75
        return np.stack([(mid + side) * (1 - pan), (mid - side) * (1 + pan)], 1)

    one = shape(take(rec), tone)
    two = shape(take(rec, cents=4, delay=9.6)[:, ::-1],
                lambda f: tone(f) * bell(f, 700, .8, 1.5) * bell(f, 2600, 1, -3))
    return place(one, -.22) + .7 * place(two, .28)


def string(binary, semitones, second=False):
    """A simulated string, tuned to within a cent. Two slightly different plucks per string."""
    hz, low = SA * 2 ** (semitones / 12), semitones == -12
    drive, seconds = hz, 9.5
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "s.f32"
        for _ in range(3):
            subprocess.run([binary, str(drive), str(seconds), *((".0038", ".41") if second else (".0042", ".36")),
                            str(out), "4e-5" if low else "2e-5", ".22" if low else ".30",
                            *((".0106", "1.8e-5") if second else (".010", "2e-5"))], check=True)
            x = np.fromfile(out, "<f4").astype(float)
            y = x[2 * SR:int(3.5 * SR)]
            spec = abs(np.fft.rfft(y * np.hanning(len(y)), 1 << 20))
            f = np.fft.rfftfreq(1 << 20, 1 / SR)
            near = (f > hz * .95) & (f < hz * 1.05)
            drive *= hz / f[near][np.argmax(spec[near])]
    x -= x.mean()
    x[:176] *= np.linspace(0, 1, 176)
    fade = int(1.5 * SR)
    x[-fade:] *= .5 * (1 + np.cos(np.linspace(0, np.pi, fade)))
    return x / rms(x[:2 * SR])


def spread(a, b):
    return np.stack([a + .45 * b, .45 * a + b], 1)


def lay(notes, plucks):
    """Adds notes to an empty loop at (seconds, name, gain); each rings until about its next pluck."""
    out, k = np.zeros((N, 2)), int(.07 * SR)
    for at, name, gain in plucks:
        x = notes[name][:int(CYCLE * SR)] * gain
        x[-k:] *= np.linspace(1, 0, k)[:, None]
        np.add.at(out, (int(at * SR) + np.arange(len(x))) % N, x)
    return out


def split_pa(x):
    """Separates the partials only the Pa string has (its odd ones) from everything else."""
    pa = SA * .75

    def keep(f):
        nearest = 2 * np.round((f / pa - 1) / 2) + 1
        width = np.minimum(4 + .008 * f, 22)
        inside = np.clip(1.5 - abs(f - nearest * pa) / width, 0, 1)
        return 1 - .97 * inside * (f < 3500) * (f > 60)

    rest = shape(x, keep)
    return rest, x - rest


def colour(x):
    """Log spectrum in dB, smoothed over a third of an octave."""
    f = np.fft.rfftfreq(len(x), 1 / SR)
    power = np.concatenate([[0], np.cumsum((abs(np.fft.rfft(x, axis=0)) ** 2).sum(1))])
    centres = np.geomspace(60, 16000, 60)
    lo, hi = (np.searchsorted(f, centres * 2 ** s) for s in (-1 / 6, 1 / 6))
    return centres, 10 * np.log10((power[hi] - power[lo]) / (hi - lo) + 1e-20)


def recolour(x, target, limit=15):
    centres, now = colour(x)
    gain = target - now
    gain = np.clip(gain - np.median(gain), -limit, limit)
    return shape(x, lambda f: 10 ** (np.interp(np.log(np.maximum(f, 1)), np.log(centres), gain) / 20))


def room(x, wet=.22):
    rng = np.random.default_rng(5)
    t = np.arange(int(1.1 * SR)) / SR
    ir = np.zeros((N, 2))
    ir[:len(t)] = rng.normal(size=(len(t), 2)) * np.exp(-t / .17)[:, None]
    ir[:int(.012 * SR)] = 0
    f = np.fft.rfftfreq(N, 1 / SR)
    damp = 1 / np.sqrt(1 + (f / 3200) ** 2) / np.sqrt(1 + (180 / np.maximum(f, 1)) ** 4)
    y = np.fft.irfft(np.fft.rfft(x, axis=0) * np.fft.rfft(ir, axis=0) * damp[:, None], N, axis=0)
    return x + wet * y / rms(y) * rms(x)


def raise_pitch(x, semitones):
    """Higher by `semitones` at the same speed: a phase vocoder with locked peaks, then resampling."""
    if semitones == 0:
        return x
    ratio, size, hop = 2 ** (semitones / 12), 8192, 1024
    tiled = np.vstack([x, x[:4 * SR]])
    want = int((N + SR) * ratio) + size
    win = np.hanning(size + 1)[:-1]
    out, norm = np.zeros((want + size, 2)), np.zeros(want + size)
    advance = 2 * np.pi * hop * np.arange(size // 2 + 1) / size
    phase = None
    for k in range(want // hop):
        at = int(k * hop / ratio)
        if at + size + hop > len(tiled):
            break
        now = np.fft.rfft(tiled[at + hop:at + hop + size] * win[:, None], axis=0)
        before = np.fft.rfft(tiled[at:at + size] * win[:, None], axis=0)
        mono = now.sum(1)
        if phase is None:
            turn = np.zeros(len(mono))
            phase = np.angle(mono)
        else:
            step = np.angle(mono) - np.angle(before.sum(1)) - advance
            step = advance + step - 2 * np.pi * np.round(step / (2 * np.pi))
            mag = abs(mono)
            peaks = np.flatnonzero((mag[2:-2] >= mag[1:-3]) & (mag[2:-2] > mag[3:-1])
                                   & (mag[2:-2] > mag[:-4]) & (mag[2:-2] > mag[4:])) + 2
            owner = peaks[np.searchsorted((peaks[1:] + peaks[:-1]) / 2, np.arange(len(mono)))]
            turn = (last[owner] + step[owner]) - np.angle(mono)[owner]
            phase = np.angle(mono) + turn
        last = phase
        frame = np.fft.irfft(now * np.exp(1j * turn)[:, None], size, axis=0) * win[:, None]
        out[k * hop:k * hop + size] += frame
        norm[k * hop:k * hop + size] += win ** 2
    out /= np.maximum(norm, 1e-3)[:, None]
    at = np.arange(N + int(.5 * SR)) * ratio + size  # past the vocoder's fade-in
    y = np.stack([np.interp(at, np.arange(len(out)), out[:, c]) for c in (0, 1)], 1)
    y = np.roll(close_loop(y, N), int(size / ratio), 0)
    centres, target = colour(x)
    # A higher tanpura is a smaller one: let its body rise by half the interval, not all of it.
    half = np.interp(np.log(centres / 2 ** (semitones / 24)), np.log(centres), target)
    return recolour(y, half, limit=9)


def save(x, path):
    pad = int(PAD * SR)
    x = np.vstack([x[-pad:], x, x[:pad]])
    pcm = (np.clip(x, -1, 1) * 32767).round().astype("<i2").tobytes()
    with tempfile.TemporaryDirectory() as tmp:
        wav = str(Path(tmp) / "t.wav")
        subprocess.run(["ffmpeg", "-v", "error", "-f", "s16le", "-ac", "2", "-ar", str(SR), "-i", "-", wav],
                       input=pcm, check=True)
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "192000", "-q", "127", wav, str(path)], check=True)


def main():
    folder = HERE.parent / "Pancham/Resources/Sounds"
    with tempfile.TemporaryDirectory() as tmp:
        binary = str(Path(tmp) / "string")
        subprocess.run(["clang", "-O3", "-ffast-math", "-o", binary, str(HERE / "tanpura_string.c")], check=True)
        names = {**FIRST, "sa": 0, "low": -12}
        with ThreadPoolExecutor(6) as pool:
            jobs = {(n, s): pool.submit(string, binary, st, s) for n, st in names.items() for s in (False, True)}
            notes = {n: spread(jobs[n, False].result(), jobs[n, True].result()) for n in names}

    pair = side_by_side(recording())
    pair /= rms(pair)
    without_pa, only_pa = split_pa(pair)
    firsts = [t - START for t in PA_PLUCKS]
    firsts += [t + 9.6 for t in firsts]  # the second tanpura's

    def build(first, root):
        body = lay(notes, [((c + t) * CYCLE, first if n == "pa" else n, g) for c in range(6)
                           for t, n, g in ((0, "pa", .85), (.25, "sa", .95), (.47, "sa", .95), (.69, "low", 1.0))])
        body = shape(body, lambda f: highpass(f) / np.sqrt(1 + (f / 380) ** 6))
        if first == "pa":
            x = pair
        else:
            new = lay(notes, [(t, first, 1 if i < 6 else .7) for i, t in enumerate(firsts)])
            new = recolour(new, colour(pair)[1])
            # The odd partials are about half of the string that was taken out.
            x = without_pa + new / rms(new) * rms(only_pa) * np.sqrt(2)
        x = raise_pitch(room(x + .35 * body / rms(body)), ROOTS[root])
        save(x / rms(x) * LEVEL, folder / f"tanpura-{first}-{root}.m4a")

    with ThreadPoolExecutor(3) as pool:
        for job in [pool.submit(build, first, root) for root in ROOTS for first in FIRST]:
            job.result()


if __name__ == "__main__":
    main()
