#!/usr/bin/env python3
"""Deterministic generator for UITestFixtures/uitest_line_cover.pdf.

Produces the one-page synthetic document opened by the `--lineCoverDoc`
DEBUG launch hook (see ResectaApp.swift) and `LineCoverUITests`: a Letter
page with two text lines and ONE `/Line` annotation, 12 pt wide and black,
drawn across the number on the first line, as a sender might "black out"
a word with a line tool. The second line carries the word the test's
search boxes, so the run has a box to redact.

Every value is fictional. Nothing here derives from a real document.

Output is byte-reproducible: the file is assembled from literal bytes
(no library, no dates, no document ID), so the tracked fixture matches
this script exactly on any machine.

Usage:  python3 Scripts/generate_uitest_line_cover.py
Needs:  python3 only (no reportlab)
"""

import os

OUT = os.path.join(os.path.dirname(__file__), os.pardir,
                   "UITestFixtures", "uitest_line_cover.pdf")

PAGE_W, PAGE_H = 612, 792
# "SSN 123-45-6789" in 12 pt Helvetica at 72, 720: the number runs from
# x 100 to about 168. The line runs along y 724, 12 pt wide, over x 94-174
# (PDF user space, origin bottom-left).
LINE_RECT = (94, 716, 174, 732)
LINE_WIDTH = 12


def content_stream() -> bytes:
    ops = [
        "BT",
        "/F1 12 Tf",
        "72 720 Td",
        "(SSN 123-45-6789) Tj",
        "ET",
        "BT",
        "/F1 12 Tf",
        "72 690 Td",
        "(Sample reference 77) Tj",
        "ET",
    ]
    return ("\n".join(ops) + "\n").encode("ascii")


def appearance() -> bytes:
    x0, y0, x1, y1 = LINE_RECT
    w, h = x1 - x0, y1 - y0
    ops = f"0 G {LINE_WIDTH} w 0 {h // 2} m {w} {h // 2} l S\n".encode("ascii")
    return (f"<< /Type /XObject /Subtype /Form /BBox [0 0 {w} {h}] "
            f"/Length {len(ops)} >>\nstream\n").encode("ascii") + ops + b"endstream"


def build() -> bytes:
    x0, y0, x1, y1 = LINE_RECT
    mid = (y0 + y1) // 2
    stream = content_stream()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        (f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {PAGE_W} {PAGE_H}] "
         f"/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R "
         f"/Annots [6 0 R] >>").encode("ascii"),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        (f"<< /Length {len(stream)} >>\nstream\n".encode("ascii")
         + stream + b"endstream"),
        (f"<< /Type /Annot /Subtype /Line /Rect [{x0} {y0} {x1} {y1}] "
         f"/L [{x0} {mid} {x1} {mid}] /BS << /W {LINE_WIDTH} >> /C [0 0 0] "
         f"/F 4 /AP << /N 7 0 R >> /P 3 0 R >>").encode("ascii"),
        appearance(),
    ]

    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode("ascii") + body + b"\nendobj\n"

    xref_at = len(out)
    out += f"xref\n0 {len(objects) + 1}\n".encode("ascii")
    out += b"0000000000 65535 f \n"
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode("ascii")
    out += (f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
            f"startxref\n{xref_at}\n%%EOF\n").encode("ascii")
    return bytes(out)


def main():
    data = build()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as f:
        f.write(data)
    print(f"wrote {os.path.normpath(OUT)} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
