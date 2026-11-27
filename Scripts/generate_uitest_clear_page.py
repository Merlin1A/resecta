#!/usr/bin/env python3
"""Deterministic generator for the four clear-page fixtures:
UITestFixtures/uitest_clear_page.pdf, uitest_clear_page_turned.pdf,
uitest_clear_page_turned270.pdf and uitest_clear_pages_mixed.pdf.

The documents opened by the `--clearPageDoc`, `--clearPageTurnedDoc`,
`--clearPageTurned270Doc` and `--clearPagesMixedDoc` DEBUG launch hooks (see
ResectaApp.swift). Each page has a heading near its top and a short
paragraph near its bottom, so it has a real text layer, and between them a
clear block that holds only what is listed. Text is Helvetica 12 unless
said. Every position is in points of the page as shown, from its
bottom-left corner.

- uitest_clear_page.pdf: Letter, 612 x 792, unturned, crop box = media box.
  Clear block x 156-456, y 246-546; the word "Wrenlowe" (made up), its box
  centred at (214, 515), the share (0.35, 0.65).
- uitest_clear_page_turned.pdf: media box 612 x 792, crop box x 36, y 54,
  540 x 684, /Rotate 90, so it is shown 684 wide and 540 tall. As shown:
  clear block x 192-492, y 170-370; the word reading upright, its box
  centred at (239, 351), the share (0.35, 0.65).
- uitest_clear_page_turned270.pdf: media box 612 x 792, crop box x 22,
  y 48, 552 x 696, /Rotate 270, so it is shown 696 wide and 552 tall. As
  shown: clear block x 198-498, y 176-376; the word reading upright, its
  box centred at (432, 205): on the other side of the centre from the
  turned page's word, on both axes.
- uitest_clear_pages_mixed.pdf: two pages of different sizes.
  - Page 1: Letter, unturned, crop box = media box. Clear block x 96-516,
    y 172-612, holding four things: the pair "Quillon Quillon" on one line
    from x 150, its line centred at y 562; the wrap, "Brindle" alone from
    x 396 centred at y 482 and "Oakhurst" alone at the start of the next
    line from x 150 centred at y 467.6, so the page's text reads
    "Brindle Oakhurst" across the line break; a "!" at 6 pt from x 312.51,
    centred at y 298.79, which lies in the fill of a hand box whose own
    rectangle it stays clear of; and a "#" at 6 pt centred at (440, 312).
    Neither mark appears anywhere else in the file.
  - Page 2: media box 612 x 792, crop box x 40.2, y 31.6, 500.3 x 700.7,
    unturned: a size that is not a whole number of pixels at 150. Its
    heading stands at the top left (x under 250) and its clear block,
    x 290-490, y 440.7-640.7, holds nothing.

On every page no text lies within 16 pt of the left or the top edge as
shown. Everything is drawn in the page as shown and mapped to the stored
page through the turn and the crop box's origin.

Every value is fictional. Nothing here derives from a real document.

Output is byte-reproducible: the file is assembled from literal bytes
(no library, no dates, no document ID), so the tracked fixtures match
this script exactly on any machine.

Usage:  python3 Scripts/generate_uitest_clear_page.py
Needs:  python3 only (no reportlab)
"""

import os

HERE = os.path.dirname(__file__)
WORD = "Wrenlowe"
SIZE = 12
MARK_SIZE = 6
# Helvetica's widths (per 1000) for the letters the clear blocks hold.
WIDTHS = {"W": 944, "r": 333, "e": 556, "n": 556, "l": 222, "o": 556, "w": 722,
          "Q": 778, "u": 556, "i": 222, " ": 278, "B": 667, "d": 556, "O": 778,
          "a": 556, "k": 500, "h": 556, "s": 500, "t": 278, "!": 278, "#": 556}
# The text box's middle above the baseline, per 1000 of the size:
# half of Helvetica's ascender (718) less its descender (207).
MIDDLE = (718 - 207) / 2


def word_width(word: str = WORD, size: float = SIZE) -> float:
    return sum(WIDTHS[c] for c in word) * size / 1000


def baseline(centre_y: float, size: float) -> float:
    return centre_y - MIDDLE * size / 1000


def stream_object(dictionary: str, data: bytes) -> bytes:
    return (f"<< {dictionary}/Length {len(data)} >>\nstream\n".encode("ascii")
            + data + b"\nendstream")


def fmt(v: float) -> str:
    return f"{v:.3f}".rstrip("0").rstrip(".")


def text(font: str, size: float, shown_at, line: str, to_stored) -> str:
    """One line of text whose baseline starts at `shown_at` in the page as
    shown, upright as shown; `to_stored` maps a shown point to the stored
    page and gives the text matrix's turn."""
    (x, y), (a, b, c, d) = to_stored(shown_at)
    return (f"BT\n/{font} {fmt(size)} Tf\n{fmt(a)} {fmt(b)} {fmt(c)} {fmt(d)} {fmt(x)} {fmt(y)} Tm\n"
            f"({line}) Tj\nET\n")


def frame_lines(shown_h):
    """The heading near the top and the paragraph near the foot: (font
    size, baseline start as shown, text)."""
    return [
        (14, (72, shown_h - 52), "Clear page fixture"),
        (11, (72, 80), "A short paragraph near the foot of the page, so the page"),
        (11, (72, 66), "carries a real text layer around its clear block."),
    ]


def page_content(shown_w, shown_h, word_centre, to_stored) -> bytes:
    cx, cy = word_centre
    word_at = (cx - word_width() / 2, baseline(cy, SIZE))
    lines = frame_lines(shown_h) + [(SIZE, word_at, WORD)]
    return content(lines, to_stored)


def content(lines, to_stored) -> bytes:
    return "".join(text("F1", size, at, line, to_stored) for size, at, line in lines).encode("ascii")


def mixed_page_1() -> bytes:
    lines = frame_lines(792) + [
        (SIZE, (150, baseline(562, SIZE)), "Quillon Quillon"),
        (SIZE, (396, baseline(482, SIZE)), "Brindle"),
        (SIZE, (150, baseline(467.6, SIZE)), "Oakhurst"),
        (MARK_SIZE, (312.51, baseline(298.79, MARK_SIZE)), "!"),
        (MARK_SIZE, (440 - word_width("#", MARK_SIZE) / 2, baseline(312, MARK_SIZE)), "#"),
    ]
    return content(lines, unturned)


def mixed_page_2() -> bytes:
    return content(frame_lines(700.7), lambda p: ((40.2 + p[0], 31.6 + p[1]), (1, 0, 0, 1)))


def build(media, crop, rotate, shown_w, shown_h, word_centre, to_stored) -> bytes:
    return build_pages([(media, crop, rotate, page_content(shown_w, shown_h, word_centre, to_stored))])


def build_pages(pages) -> bytes:
    """Pages of (media, crop, rotate, content). Objects: 1 the catalog, 2
    the page tree, 3 the first page, 4 the font, 5 its content; then each
    further page and its content."""
    numbers = [3] + [6 + 2 * i for i in range(len(pages) - 1)]
    kids = " ".join(f"{n} 0 R" for n in numbers)
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>".encode("ascii"),
    ]
    page_objects = []
    for n, (media, crop, rotate, data) in zip(numbers, pages):
        crop_entry = "" if crop is None else f"/CropBox [{' '.join(fmt(v) for v in crop)}] "
        rotate_entry = "" if rotate == 0 else f"/Rotate {rotate} "
        contents = 5 if n == 3 else n + 1
        page_objects.append((
            (f"<< /Type /Page /Parent 2 0 R /MediaBox [{' '.join(fmt(v) for v in media)}] {crop_entry}"
             f"{rotate_entry}/Resources << /Font << /F1 4 0 R >> >> /Contents {contents} 0 R >>").encode("ascii"),
            stream_object("", data)))
    objects += [page_objects[0][0], b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>", page_objects[0][1]]
    for page, stream in page_objects[1:]:
        objects += [page, stream]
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


def unturned(p):
    return p, (1, 0, 0, 1)


# Turned 90: the crop box (36, 54, 540 x 684) shown 684 wide, 540 tall. A
# shown point (x, y) is the stored point (36 + 540 - y, 54 + x), and text
# upright as shown runs up the stored page.
def turned(p):
    x, y = p
    return (36 + 540 - y, 54 + x), (0, 1, -1, 0)


# Turned 270: the crop box (22, 48, 552 x 696) shown 696 wide, 552 tall. A
# shown point (x, y) is the stored point (22 + y, 48 + 696 - x), and text
# upright as shown runs down the stored page.
def turned270(p):
    x, y = p
    return (22 + y, 48 + 696 - x), (0, -1, 1, 0)


def main():
    files = {
        "uitest_clear_page.pdf": build((0, 0, 612, 792), None, 0, 612, 792, (214, 515), unturned),
        "uitest_clear_page_turned.pdf": build((0, 0, 612, 792), (36, 54, 576, 738), 90, 684, 540, (239, 351), turned),
        "uitest_clear_page_turned270.pdf": build((0, 0, 612, 792), (22, 48, 574, 744), 270, 696, 552, (432, 205),
                                                 turned270),
        "uitest_clear_pages_mixed.pdf": build_pages([
            ((0, 0, 612, 792), None, 0, mixed_page_1()),
            ((0, 0, 612, 792), (40.2, 31.6, 540.5, 732.3), 0, mixed_page_2()),
        ]),
    }
    for name, data in files.items():
        path = os.path.join(HERE, os.pardir, "UITestFixtures", name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
        print(f"wrote {os.path.normpath(path)} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
