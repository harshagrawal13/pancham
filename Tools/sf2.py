#!/usr/bin/env python3
"""Writes the small SoundFonts (.sf2) that the app's samplers load: one preset, one instrument, one zone per sample."""
import math
import os
import struct

CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cache")
os.makedirs(CACHE, exist_ok=True)

# Generator operators
GEN_KEYRANGE = 43
GEN_ATTACK = 34
GEN_RELEASE = 38
GEN_ROOTKEY = 58
GEN_SAMPLEID = 53
GEN_FINETUNE = 52

def timecents(seconds):
    if seconds <= 0:
        return -12000
    return int(round(1200.0 * math.log2(seconds)))

def chunk(cid, data):
    out = cid + struct.pack("<I", len(data)) + data
    if len(data) % 2:
        out += b"\x00"
    return out

def listchunk(ltype, data):
    return chunk(b"LIST", ltype + data)

def name20(s):
    b = s.encode("ascii", "replace")[:20]
    return b + b"\x00" * (20 - len(b))

def build_sf2(name, regions_pcm, attack_s, release_s):
    """regions_pcm: list of dicts {name,pcm,rate,root,lokey,hikey}, and optionally cents, which retunes the sample."""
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
        shdr += (name20(r["name"]) + struct.pack(
            "<IIIIIBbHH", start, end, startloop, endloop, r["rate"],
            r["root"], 0, 0, 1))  # type 1 = mono
    shdr += name20("EOS") + struct.pack("<IIIIIBbHH", 0, 0, 0, 0, 0, 0, 0, 0, 0)

    # instrument generators
    igen = b""
    ibag = b""
    imod = struct.pack("<HHhHH", 0, 0, 0, 0, 0)  # single terminal mod

    def gen(op, amount):
        return struct.pack("<HH", op, amount & 0xFFFF)

    # global zone: amp envelope
    ibag += struct.pack("<HH", len(igen) // 4, 0)
    igen += gen(GEN_ATTACK, timecents(attack_s))
    igen += gen(GEN_RELEASE, timecents(release_s))

    for i, r in enumerate(regions_pcm):
        ibag += struct.pack("<HH", len(igen) // 4, 0)
        igen += gen(GEN_KEYRANGE, r["lokey"] | (r["hikey"] << 8))
        igen += gen(GEN_ROOTKEY, r["root"])
        if r.get("cents"):
            igen += gen(GEN_FINETUNE, r["cents"])
        igen += gen(GEN_SAMPLEID, i)  # sampleID must be last in the zone
    ibag += struct.pack("<HH", len(igen) // 4, 0)  # terminal bag
    igen += gen(0, 0)  # terminal gen

    inst = name20(name) + struct.pack("<H", 0)
    inst += name20("EOI") + struct.pack("<H", (len(ibag) // 4) - 1)

    # preset layer -> instrument 0
    pgen = struct.pack("<HH", 41, 0) + struct.pack("<HH", 0, 0)  # instrument, terminal
    pbag = struct.pack("<HH", 0, 0) + struct.pack("<HH", 1, 1)   # zone, terminal
    pmod = struct.pack("<HHhHH", 0, 0, 0, 0, 0)
    phdr = (name20(name) + struct.pack("<HHHIII", 0, 0, 0, 0, 0, 0)
            + name20("EOP") + struct.pack("<HHHIII", 0, 0, 1, 0, 0, 0))

    info = listchunk(b"INFO",
                     chunk(b"ifil", struct.pack("<HH", 2, 1))
                     + chunk(b"isng", b"EMU8000\x00")
                     + chunk(b"INAM", name20(name)))
    sdta = listchunk(b"sdta", chunk(b"smpl", bytes(smpl)))
    pdta = listchunk(b"pdta",
                     chunk(b"phdr", phdr) + chunk(b"pbag", pbag)
                     + chunk(b"pmod", pmod) + chunk(b"pgen", pgen)
                     + chunk(b"inst", inst) + chunk(b"ibag", ibag)
                     + chunk(b"imod", imod) + chunk(b"igen", igen)
                     + chunk(b"shdr", shdr))
    return chunk(b"RIFF", b"sfbk" + info + sdta + pdta)
