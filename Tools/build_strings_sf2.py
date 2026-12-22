#!/usr/bin/env python3
"""Compile a full-range CC0 Orchestral String Ensemble SoundFont (vsco-strings.sf2)
from Versilian Studios Chamber Orchestra 2 Community Edition (VSCO-2-CE):
  - Cello section (CelloEnsSusVib.sfz)  for MIDI 0..52  (deep bass / mandra)
  - Viola section (ViolaEnsSusVib.sfz)  for MIDI 53..59 (warm lower-mid)
  - Violin section (ViolinEnsSusVib.sfz) for MIDI 60..127 (silky melody & taar)

Prevents the boxy sound of pitching cello samples up into violin range.
"""
import math
import os
import re
import struct
import subprocess
import sys
import urllib.parse
import urllib.request
import wave

RAW = "https://raw.githubusercontent.com/sgossner/VSCO-2-CE/SFZ/"
WORK = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(WORK, "cache")
os.makedirs(CACHE, exist_ok=True)

FIXED_VEL = 100
TRIM_SECONDS = 6.5
FADE = 0.25

GEN_ATTACK = 34
GEN_RELEASE = 38
GEN_KEYRANGE = 43
GEN_SAMPLEID = 53
GEN_ROOTKEY = 58


def fetch_sfz(name: str) -> str:
    url = RAW + urllib.parse.quote(name)
    return urllib.request.urlopen(url, timeout=25).read().decode("utf-8", "replace")


def parse_sfz(txt: str):
    m = re.search(r"default_path=(.+)", txt)
    default_path = m.group(1).strip().replace("\\", "/") if m else ""
    regions = []
    for blk in txt.split("<region>")[1:]:
        r = {}
        for key in ("sample", "lokey", "hikey", "pitch_keycenter", "lovel", "hivel"):
            mm = re.search(key + r"\s*=\s*(.+)", blk)
            if mm:
                r[key] = mm.group(1).strip()
        if "sample" in r:
            regions.append(r)
    return default_path, regions


def get_pcm(default_path: str, sample: str):
    rel = (default_path.rstrip("/\\") + "/" + sample).replace("\\", "/")
    safe_name = rel.replace("/", "_")
    cache_src = os.path.join(CACHE, safe_name)
    cache_mono = os.path.join(CACHE, "m_" + safe_name + ".wav")
    if not os.path.exists(cache_src):
        url = RAW + urllib.parse.quote(rel)
        data = urllib.request.urlopen(url, timeout=30).read()
        with open(cache_src, "wb") as f:
            f.write(data)
    if not os.path.exists(cache_mono):
        dur = float(
            subprocess.check_output(
                [
                    "ffprobe", "-v", "error",
                    "-show_entries", "format=duration",
                    "-of", "default=nk=1:nw=1", cache_src,
                ]
            ).strip()
        )
        target = min(dur, TRIM_SECONDS)
        fstart = max(0.0, target - FADE)
        # Gentle high-pass + de-box EQ baked into sample prep + clean fade out
        subprocess.check_call(
            [
                "ffmpeg", "-y", "-loglevel", "error", "-i", cache_src,
                "-ac", "1", "-ar", "44100", "-sample_fmt", "s16",
                "-t", f"{target:.3f}",
                "-af", f"highpass=f=65,equalizer=f=320:t=q:w=1.2:g=-3,treble=g=2.5:f=4200,afade=t=out:st={fstart:.3f}:d={FADE}",
                cache_mono,
            ]
        )
    with wave.open(cache_mono, "rb") as w:
        rate = w.getframerate()
        pcm = w.readframes(w.getnframes())
    return pcm, rate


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


def build_sf2(name: str, regions_pcm: list[dict], attack_s: float, release_s: float) -> bytes:
    GAP = 46
    smpl = bytearray()
    shdr = b""
    for r in regions_pcm:
        start = len(smpl) // 2
        smpl += r["pcm"]
        end = len(smpl) // 2
        smpl += b"\x00\x00" * GAP
        startloop = start + 8
        endloop = end - 8 if (end - 8) > startloop else end - 1
        shdr += name20(r["name"]) + struct.pack(
            "<IIIIIBbHH", start, end, startloop, endloop, r["rate"], r["root"], 0, 0, 1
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

    for i, r in enumerate(regions_pcm):
        ibag += struct.pack("<HH", len(igen) // 4, 0)
        igen += gen(GEN_KEYRANGE, r["lokey"] | (r["hikey"] << 8))
        igen += gen(GEN_ROOTKEY, r["root"])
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


def collect_zones(sfz_name: str, clip_lo: int, clip_hi: int, prefix: str) -> list[dict]:
    txt = fetch_sfz(sfz_name)
    default_path, regions = parse_sfz(txt)
    chosen = []
    for r in regions:
        lo = int(r.get("lovel", 0))
        hi = int(r.get("hivel", 127))
        if lo <= FIXED_VEL <= hi:
            chosen.append(r)
    chosen.sort(key=lambda r: int(r["lokey"]))

    out = []
    for r in chosen:
        r_lo = int(r["lokey"])
        r_hi = int(r["hikey"])
        lo = max(r_lo, clip_lo)
        hi = min(r_hi, clip_hi)
        if lo > hi:
            continue
        pcm, rate = get_pcm(default_path, r["sample"])
        out.append(
            dict(
                name=f"{prefix}_{r['pitch_keycenter']}",
                pcm=pcm,
                rate=rate,
                root=int(r["pitch_keycenter"]),
                lokey=lo,
                hikey=hi,
            )
        )
        sys.stdout.write(".")
        sys.stdout.flush()
    return out


def main() -> None:
    print("Building full-range Orchestral Strings (Cello + Viola + Violin)...")
    zones = []
    zones += collect_zones("CelloEnsSusVib.sfz", 0, 52, "cel")
    zones += collect_zones("ViolaEnsSusVib.sfz", 53, 59, "vla")
    zones += collect_zones("ViolinEnsSusVib.sfz", 60, 127, "vln")
    print()

    # Ensure gapless coverage from 0 to 127
    zones.sort(key=lambda z: z["lokey"])
    if zones:
        zones[0]["lokey"] = 0
        zones[-1]["hikey"] = 127
        for i in range(len(zones) - 1):
            if zones[i]["hikey"] + 1 < zones[i + 1]["lokey"]:
                zones[i]["hikey"] = zones[i + 1]["lokey"] - 1

    sf2 = build_sf2("Orchestral Strings", zones, attack_s=0.06, release_s=0.45)
    out = os.path.join(os.path.dirname(WORK), "Pancham", "Resources", "Sounds", "vsco-strings.sf2")
    with open(out, "wb") as f:
        f.write(sf2)
    print(f"Wrote {out} ({len(sf2) / 1e6:.2f} MB, {len(zones)} zones)")


if __name__ == "__main__":
    main()
