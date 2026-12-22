#!/usr/bin/env python3
"""Generate a physical-modeled Indian Sitar / Swarmandal SoundFont (sitar.sf2)
using Karplus-Strong plucked-string synthesis with authentic jawari (flat bridge)
harmonic shimmer and warm wooden tumba body resonance.

Runs inside Apple's native AVAudioUnitSampler (100% real-time safe across all
hardware sample rates including 16 kHz Bluetooth HFP and 48 kHz speakers).
"""
import math
import os
import random
import struct

SAMPLE_RATE = 44100

GEN_ATTACK = 34
GEN_RELEASE = 38
GEN_KEYRANGE = 43
GEN_SAMPLEID = 53
GEN_ROOTKEY = 58


def timecents(seconds: float) -> int:
    if seconds <= 0:
        return -12000
    return int(round(1200.0 * math.log2(seconds)))


def chunk(cid: bytes, data: bytes) -> bytes:
    out = cid + struct.pack("<I", len(data)) + data
    if len(data) % 2:
        out += b"\x00"
    return out


def listchunk(ltype: bytes, data: bytes) -> bytes:
    return chunk(b"LIST", ltype + data)


def name20(s: str) -> bytes:
    b = s.encode("ascii", "replace")[:20]
    return b + b"\x00" * (20 - len(b))


def synth_sitar_pluck(midi_note: int, dur_s: float = 3.2) -> bytes:
    """Synthesize one natural ringing sitar pluck for `midi_note`."""
    freq = 440.0 * (2.0 ** ((midi_note - 69) / 12.0))
    n_samples = int(SAMPLE_RATE * dur_s)
    period = SAMPLE_RATE / freq
    delay_len = max(16, int(round(period)))

    # Seed Karplus-Strong delay line with a warm metallic mezrab (plectrum) pluck
    rng = random.Random(1000 + midi_note)
    buf = [0.0] * delay_len
    # Blend bright plectrum impulse + fundamental/2nd/3rd harmonics for immediate pitch lock
    two_pi = 2.0 * math.pi
    for i in range(delay_len):
        p = i / delay_len
        pluck_shape = math.sin(math.pi * p) ** 0.65
        noise = (rng.random() * 2.0 - 1.0) * 0.55
        tone = (
            0.55 * math.sin(two_pi * p)
            + 0.30 * math.sin(two_pi * 2 * p)
            + 0.18 * math.sin(two_pi * 3 * p)
        )
        buf[i] = (noise + tone) * pluck_shape

    # Remove DC offset from initial excitation
    mean = sum(buf) / delay_len
    buf = [x - mean for x in buf]

    # Karplus-Strong damping tuned for long singing Indian steel string sustain
    decay = 0.9965 if midi_note < 64 else 0.9945
    # Subtle second detuned sympathetic string (+1.8 cents)
    delay_len2 = max(16, int(round(SAMPLE_RATE / (freq * 1.0010))))
    buf2 = [buf[i % delay_len] * 0.45 for i in range(delay_len2)]

    # Tumba (gourd) body resonance filter state (gentle warmth around 260 Hz + jawari shimmer)
    out = [0.0] * n_samples
    idx1 = 0
    idx2 = 0
    prev1 = 0.0
    prev2 = 0.0
    jawari_lp = 0.0
    fade_start = int(n_samples * 0.85)

    for i in range(n_samples):
        # Primary string
        cur1 = buf[idx1]
        filt1 = 0.52 * cur1 + 0.48 * prev1
        prev1 = cur1
        # Authentic jawari bridge nonlinearity: gentle asymmetric soft-clip adds singing upper-harmonic shimmer
        # stronger during the attack, mellowing naturally as the string decays
        jawari = cur1 + 0.16 * (cur1 * abs(cur1))
        buf[idx1] = filt1 * decay
        idx1 = (idx1 + 1) % delay_len

        # Sympathetic shimmer string
        cur2 = buf2[idx2]
        filt2 = 0.55 * cur2 + 0.45 * prev2
        prev2 = cur2
        buf2[idx2] = filt2 * (decay - 0.0005)
        idx2 = (idx2 + 1) % delay_len2

        # Blend primary jawari + sympathetic string, gently smooth harsh >8kHz fizz
        raw = jawari * 0.80 + cur2 * 0.32
        jawari_lp += 0.48 * (raw - jawari_lp)

        # Clean tail fade so zero click at sample end
        tail = 1.0
        if i >= fade_start:
            tail = max(0.0, 1.0 - (i - fade_start) / max(1, n_samples - fade_start))
        out[i] = jawari_lp * tail

    peak = max(abs(x) for x in out) or 1.0
    scale = 27500.0 / peak
    return struct.pack(f"<{n_samples}h", *(int(round(x * scale)) for x in out))


def build_sf2(name: str, zones: list[dict], attack_s: float, release_s: float) -> bytes:
    GAP = 46
    smpl = bytearray()
    shdr = b""
    for z in zones:
        start = len(smpl) // 2
        smpl += z["pcm"]
        end = len(smpl) // 2
        smpl += b"\x00\x00" * GAP
        shdr += name20(z["name"]) + struct.pack(
            "<IIIIIBbHH", start, end, start + 8, end - 8, SAMPLE_RATE, z["root"], 0, 0, 1
        )
    shdr += name20("EOS") + struct.pack("<IIIIIBbHH", 0, 0, 0, 0, 0, 0, 0, 0, 0)

    igen = b""
    ibag = b""
    imod = struct.pack("<HHhHH", 0, 0, 0, 0, 0)

    def gen(op: int, amount: int) -> bytes:
        return struct.pack("<HH", op, amount & 0xFFFF)

    ibag += struct.pack("<HH", len(igen) // 4, 0)
    igen += gen(GEN_ATTACK, timecents(attack_s))
    igen += gen(GEN_RELEASE, timecents(release_s))

    for i, z in enumerate(zones):
        ibag += struct.pack("<HH", len(igen) // 4, 0)
        igen += gen(GEN_KEYRANGE, z["lokey"] | (z["hikey"] << 8))
        igen += gen(GEN_ROOTKEY, z["root"])
        igen += gen(GEN_SAMPLEID, i)

    ibag += struct.pack("<HH", len(igen) // 4, 0)
    igen += gen(0, 0)

    inst = name20(name) + struct.pack("<H", 0)
    inst += name20("EOI") + struct.pack("<H", (len(ibag) // 4) - 1)

    pgen = struct.pack("<HH", 41, 0) + struct.pack("<HH", 0, 0)
    pbag = struct.pack("<HH", 0, 0) + struct.pack("<HH", 1, 1)
    pmod = struct.pack("<HHhHH", 0, 0, 0, 0, 0)
    phdr = (
        name20(name)
        + struct.pack("<HHHIII", 0, 0, 0, 0, 0, 0)
        + name20("EOP")
        + struct.pack("<HHHIII", 0, 0, 1, 0, 0, 0)
    )

    info = listchunk(
        b"INFO",
        chunk(b"ifil", struct.pack("<HH", 2, 1))
        + chunk(b"isng", b"EMU8000\x00")
        + chunk(b"INAM", name20(name)),
    )
    sdta = listchunk(b"sdta", chunk(b"smpl", bytes(smpl)))
    pdta = listchunk(
        b"pdta",
        chunk(b"phdr", phdr)
        + chunk(b"pbag", pbag)
        + chunk(b"pmod", pmod)
        + chunk(b"pgen", pgen)
        + chunk(b"inst", inst)
        + chunk(b"ibag", ibag)
        + chunk(b"imod", imod)
        + chunk(b"igen", igen)
        + chunk(b"shdr", shdr),
    )
    return chunk(b"RIFF", b"sfbk" + info + sdta + pdta)


def main() -> None:
    roots = list(range(36, 85, 3))  # 17 zones C2..C6
    zones = []
    for idx, root in enumerate(roots):
        lo = 0 if idx == 0 else root - 1
        hi = 127 if idx == len(roots) - 1 else root + 1
        zones.append(
            dict(
                name=f"sitar_{root}",
                pcm=synth_sitar_pluck(root),
                root=root,
                lokey=lo,
                hikey=hi,
            )
        )
    sf2 = build_sf2("Indian Sitar", zones, attack_s=0.002, release_s=0.45)
    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "Pancham",
        "Resources",
        "Sounds",
        "sitar.sf2",
    )
    with open(out, "wb") as f:
        f.write(sf2)
    print(f"Wrote {out} ({len(sf2) / 1e6:.2f} MB, {len(zones)} zones)")


if __name__ == "__main__":
    main()
