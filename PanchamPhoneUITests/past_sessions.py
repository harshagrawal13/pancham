#!/usr/bin/env python3
"""Writes a few weeks of riyaz sessions for the tests to show: python3 past_sessions.py FOLDER"""

import datetime
import json
import sys
import uuid
from pathlib import Path

folder = Path(sys.argv[1])
folder.mkdir(parents=True, exist_ok=True)
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def aspect(score, remark):
    return {"score": score, "remark": remark}


def stamp(when):
    return when.strftime("%Y-%m-%dT%H:%M:%SZ")


for days, score, bpm, minutes in [(23, 58, 70, 9), (20, 63, 70, 12), (16, 61, 75, 11), (13, 68, 75, 16),
                                  (9, 72, 75, 18), (6, 70, 80, 21), (4, 76, 80, 24), (1, 81, 80, 26)]:
    start = now - datetime.timedelta(days=days, minutes=minutes)
    breakdown = {
        "date": stamp(start), "bpm": bpm, "score": score, "headline": "Your swaras are settling. Dha still wanders.",
        "arrival": aspect(score - 4, "You reach most swaras straight away."),
        "hold": aspect(score + 5, "Steady once you are there."),
        "consistency": aspect(score, "Dha lands in a different place each time."),
        "good": ["Sa and Pa are in tune every time."],
        "weakMoves": [{"from": 7, "to": 9, "count": 14, "score": 52, "fault": "slide", "faulty": 8}],
        "swaras": [{"swar": 0, "count": 40, "off": 0, "spread": 7, "score": 92},
                   {"swar": 9, "count": 28, "off": -14, "spread": 24, "score": 55}],
        "next": ["Hold Dha against the tanpura for a few breaths before you begin."],
    }
    session = {"id": str(uuid.uuid4()).upper(), "start": stamp(start), "seconds": minutes * 60, "bpm": bpm, "breakdown": breakdown}
    (folder / (session["id"].lower() + ".json")).write_text(json.dumps(session))
