#!/usr/bin/env python3
"""Generate a compact, seamlessly looped Indian Harmonium SoundFont (.sf2)
for Apple's native AVAudioUnitSampler.

Because AVAudioUnitSampler runs entirely inside CoreAudio's C++ DSP engine,
it automatically handles any hardware sample rate (16 kHz Bluetooth HFP,
44.1 kHz, 48 kHz, 96 kHz) with zero Swift audio-thread locks or format glitches.
"""
import math
import os
import struct

SAMPLE_RATE = 44100

GEN_ATTACK = 34
GEN_RELEASE = 38
GEN_KEYRANGE = 43
GEN_SAMPLEID = 53
GEN_SAMPLEMODES = 54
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


def synth_harmonium_zone(midi_note: int) -> tuple[bytes, int, int]:
    """Synthesize a ~2.0s seamlessly looped Indian harmonium tone for `midi_note`.

    Returns (pcm16_bytes, loop_start_sample, loop_end_sample).
    """
    freq = 440.0 * (2.0 ** ((midi_note - 69) / 12.0))

    # Choose loop length as an exact integer number of fundamental cycles (~1.6s)
    # and detune the second reed by an exact +1 cycle over the loop so BOTH reeds
    # wrap phase-continuously with zero click at the loop boundary!
    target_loop_sec = 1.6
    base_cycles = max(32, int(round(freq * target_loop_sec)))
    loop_len = int(round(base_cycles * SAMPLE_RATE / freq))
    # Actual fundamental matching exact integer cycles in `loop_len`:
    f_main = base_cycles * SAMPLE_RATE / loop_len
    # Second reed completes (base_cycles + 2) cycles in `loop_len` (~1.25 Hz acoustic beat = classic harmonium chorus)
    f_chorus = (base_cycles + 2) * SAMPLE_RATE / loop_len
    # Sub-octave bass-male coupler reed (half cycles, make base_cycles even)
    if base_cycles % 2 == 1:
        base_cycles += 1
        loop_len = int(round(base_cycles * SAMPLE_RATE / freq))
        f_main = base_cycles * SAMPLE_RATE / loop_len
        f_chorus = (base_cycles + 2) * SAMPLE_RATE / loop_len
    f_sub = f_main * 0.5

    lead_in = 64
    tail_out = 64
    total_len = lead_in + loop_len + tail_out

    # Authentic warm Indian harmonium free-reed harmonic amplitudes
    harmonics = [
        (1, 1.00),
        (2, 0.58),
        (3, 0.42),
        (4, 0.24),
        (5, 0.19),
        (6, 0.12),
        (7, 0.085),
        (8, 0.055),
        (9, 0.036),
        (10, 0.022),
        (11, 0.014),
        (12, 0.008),
    ]
    use_sub = midi_note >= 52
    nyquist = SAMPLE_RATE * 0.42

    # Gentle wooden reed-box lowpass (~1700 Hz)
    dt = 1.0 / SAMPLE_RATE
    lp_alpha = (2.0 * math.pi * 1700.0 * dt) / (1.0 + 2.0 * math.pi * 1700.0 * dt)

    # Pre-run one full cycle to settle filter state so loop_start and loop_end match identically
    samples = [0.0] * total_len
    lp = 0.0
    two_pi = 2.0 * math.pi

    # Filter out harmonics above Nyquist
    main_h = [(k, a) for k, a in harmonics if k * f_main < nyquist]
    chorus_h = [(k, a) for k, a in harmonics if k * f_chorus < nyquist]
    sub_h = [(k, a) for k, a in harmonics[:6] if k * f_sub < nyquist] if use_sub else []

    for i in range(total_len):
        t = (i - lead_in) * dt
        v_main = 0.0
        for k, a in main_h:
            v_main += a * math.sin(two_pi * (k * f_main) * t)
        v_chorus = 0.0
        for k, a in chorus_h:
            v_chorus += a * math.sin(two_pi * (k * f_chorus) * t + 0.35)
        raw = v_main * 0.54 + v_chorus * 0.44
        if sub_h:
            v_sub = 0.0
            for k, a in sub_h:
                v_sub += a * math.sin(two_pi * (k * f_sub) * t)
            raw += v_sub * 0.22
        lp += lp_alpha * (raw - lp)
        samples[i] = math.tanh(lp * 0.55)

    peak = max(abs(x) for x in samples) or 1.0
    scale = 26000.0 / peak  # ~-2 dBFS clean headroom
    pcm = struct.pack(f"<{total_len}h", *(int(round(x * scale)) for x in samples))
    return pcm, lead_in, lead_in + loop_len


def build_sf2(name: str, zones: list[dict], attack_s: float, release_s: float) -> bytes:
    GAP = 46
    smpl = bytearray()
    shdr = b""
    for z in zones:
        start = len(smpl) // 2
        smpl += z["pcm"]
        end = len(smpl) // 2
        smpl += b"\x00\x00" * GAP
        startloop = start + z["loop_start"]
        endloop = start + z["loop_end"]
        shdr += name20(z["name"]) + struct.pack(
            "<IIIIIBbHH", start, end, startloop, endloop, SAMPLE_RATE, z["root"], 0, 0, 1
        )
    shdr += name20("EOS") + struct.pack("<IIIIIBbHH", 0, 0, 0, 0, 0, 0, 0, 0, 0)

    igen = b""
    ibag = b""
    imod = struct.pack("<HHhHH", 0, 0, 0, 0, 0)

    def gen(op: int, amount: int) -> bytes:
        return struct.pack("<HH", op, amount & 0xFFFF)

    # Global zone: bellows attack/release + continuous loop mode (1)
    ibag += struct.pack("<HH", len(igen) // 4, 0)
    igen += gen(GEN_ATTACK, timecents(attack_s))
    igen += gen(GEN_RELEASE, timecents(release_s))
    igen += gen(GEN_SAMPLEMODES, 1)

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
    roots = list(range(36, 85, 3))  # C2 to C6 every 3 semitones (17 zones)
    zones = []
    for idx, root in enumerate(roots):
        lo = 0 if idx == 0 else root - 1
        hi = 127 if idx == len(roots) - 1 else root + 1
        pcm, ls, le = synth_harmonium_zone(root)
        zones.append(
            dict(
                name=f"harm_{root}",
                pcm=pcm,
                loop_start=ls,
                loop_end=le,
                root=root,
                lokey=lo,
                hikey=hi,
            )
        )
    sf2 = build_sf2("Indian Harmonium", zones, attack_s=0.028, release_s=0.095)
    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "Pancham",
        "Resources",
        "Sounds",
        "harmonium.sf2",
    )
    with open(out, "wb") as f:
        f.write(sf2)
    print(f"Wrote {out} ({len(sf2) / 1e6:.2f} MB, {len(zones)} zones)")


if __name__ == "__main__":
    main()
