#!/usr/bin/env python3
"""Deterministic generator for the form and annotation fixtures.

Writes Packages/RedactionEngine/Tests/RedactionEngineTests/Fixtures/
TestResources/Forms/: one small PDF for each way a form field or an
annotation can carry something the page itself does not print, and
forms.json, which says for each file what the page prints, what only a field
or an annotation carries, and where on the page each is drawn.

Every value is invented. Nothing here derives from a real document.

Output is byte-reproducible: the files are assembled from literal bytes (no
library, no dates, no document ID, no compressor), so the tracked fixtures
match this script on any machine.

Usage:  python3 Scripts/generate_form_fixtures.py           (writes the files)
        python3 Scripts/generate_form_fixtures.py --check   (exit 1 on a difference)
Needs:  python3 only
"""

import hashlib
import json
import os
import sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "Packages", "RedactionEngine", "Tests",
                   "RedactionEngineTests", "Fixtures", "TestResources", "Forms")

W, H = 612, 792
FIELD = (100, 600, 340, 630)      # the usual place of the one field
SECOND = (100, 500, 340, 530)
THIRD = (100, 400, 340, 430)
DA = "(/Helv 12 Tf 0 g)"
HEADING = "Made for a test. Every value is invented."


def text_string(s):
    """A PDF text string: literal when ASCII, else UTF-16 with its mark."""
    if s.isascii():
        return "(" + s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)") + ")"
    return "<FEFF" + s.encode("utf-16-be").hex().upper() + ">"


class File:
    """One document: its objects in number order, pages, fields, annotations."""

    def __init__(self, pages=1, crop=None, turns=None):
        self.objects, self.count = {}, 0
        self.catalog, self.tree = self.reserve(), self.reserve()
        self.font = self.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
        self.marks_font = self.add("<< /Type /Font /Subtype /Type1 /BaseFont /ZapfDingbats >>")
        self.pages = [self.reserve() for _ in range(pages)]
        self.content = [""] * pages
        self.annots = [[] for _ in range(pages)]
        self.turns = turns or [0] * pages
        self.crop = crop
        self.fields, self.form_extra, self.catalog_extra, self.xobjects = [], "", "", ""
        self.heading = HEADING

    def reserve(self):
        self.count += 1
        return self.count

    def set(self, number, body):
        self.objects[number] = body if isinstance(body, bytes) else body.encode("latin-1")

    def add(self, body):
        number = self.reserve()
        self.set(number, body)
        return number

    def stream(self, keys, data):
        data = data if isinstance(data, bytes) else data.encode("latin-1")
        return self.add(b"<< %s /Length %d >>\nstream\n%s\nendstream" % (keys.encode("latin-1"), len(data), data))

    # What the page prints.

    def prints(self, x, y, words, size=12, page=0):
        self.content[page] += "BT /F1 %d Tf 0 g %d %d Td %s Tj ET\n" % (size, x, y, text_string(words))

    # What a field or an annotation draws.

    def drawing(self, rect, ops):
        w, h = rect[2] - rect[0], rect[3] - rect[1]
        return self.stream("/Type /XObject /Subtype /Form /BBox [0 0 %d %d] /Resources << /Font << /Helv %d 0 R /ZaDb %d 0 R >> >>"
                           % (w, h, self.font, self.marks_font), ops)

    def words(self, rect, *lines, paper=None):
        h = rect[3] - rect[1]
        ops = "" if paper is None else "%g g 0 0 %d %d re f\n" % (paper, rect[2] - rect[0], h)
        first = (h - 9) // 2 if len(lines) == 1 else h - 12
        return self.drawing(rect, ops + "/Tx BMC q BT /Helv 12 Tf 0 g 2 %d Td 14 TL %s ET Q EMC"
                            % (first, " T* ".join("%s Tj" % text_string(line) for line in lines)))

    def solid(self, rect, gray=0):
        return self.drawing(rect, "%g g 0 0 %d %d re f" % (gray, rect[2] - rect[0], rect[3] - rect[1]))

    def annotation(self, subtype, rect, page=0, F=4, **keys):
        number = self.reserve()
        body = "/Type /Annot /Subtype /%s /Rect [%d %d %d %d] /P %d 0 R /F %d" % (subtype, *rect, self.pages[page], F)
        self.set(number, "<< " + body + "".join(" /%s %s" % pair for pair in keys.items()) + " >>")
        self.annots[page].append(number)
        return number

    def field(self, rect, name=None, page=0, parent=None, F=4, **keys):
        if name is not None:
            keys["T"] = text_string(name)
        if parent is not None:
            keys["Parent"] = "%d 0 R" % parent
        number = self.annotation("Widget", rect, page, F, **keys)
        if parent is None:
            self.fields.append(number)
        return number

    def text_field(self, rect, name, value, drawn=None, paper=None, **keys):
        if drawn is not None:
            keys["AP"] = "<< /N %d 0 R >>" % self.words(rect, *([drawn] if isinstance(drawn, str) else drawn), paper=paper)
        return self.field(rect, name, FT="/Tx", V=text_string(value), DA=DA, **keys)

    def box_drawings(self, rect, on):
        w, h = rect[2] - rect[0], rect[3] - rect[1]
        frame = "0 g 1 w 1 1 %d %d re S" % (w - 2, h - 2)
        return "<< /N << /%s %d 0 R /Off %d 0 R >> >>" % (
            on, self.drawing(rect, frame + " BT /ZaDb %d Tf 3 5 Td (4) Tj ET" % (h - 4)), self.drawing(rect, frame))

    # The file.

    def body(self, form=True, rebuild=False):
        for n, page in enumerate(self.pages):
            if self.heading:
                self.prints(100, 700, self.heading, page=n)
            number = self.stream("", self.content[n])
            extra = (" /Rotate %d" % self.turns[n] if self.turns[n] else "") + (" /CropBox [%d %d %d %d]" % self.crop if self.crop else "")
            if self.annots[n]:
                extra += " /Annots [%s]" % " ".join("%d 0 R" % a for a in self.annots[n])
            self.set(page, "<< /Type /Page /Parent %d 0 R /MediaBox [0 0 %d %d]%s /Contents %d 0 R /Resources << /Font << /F1 %d 0 R >>%s >> >>"
                     % (self.tree, W, H, extra, number, self.font, self.xobjects))
        self.set(self.tree, "<< /Type /Pages /Kids [%s] /Count %d >>" % (" ".join("%d 0 R" % p for p in self.pages), len(self.pages)))
        acro = ""
        if form:
            acro = " /AcroForm << /Fields [%s] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv %d 0 R /ZaDb %d 0 R >> >>%s%s >>" % (
                " ".join("%d 0 R" % f for f in self.fields), self.font, self.marks_font,
                " /NeedAppearances true" if rebuild else "", self.form_extra)
        self.set(self.catalog, "<< /Type /Catalog /Pages %d 0 R%s%s >>" % (self.tree, acro, self.catalog_extra))
        out, places = bytearray(b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n"), {}
        for number in sorted(self.objects):
            places[number] = len(out)
            out += b"%d 0 obj\n%s\nendobj\n" % (number, self.objects[number])
        table = len(out)
        out += b"xref\n0 %d\n0000000000 65535 f \n" % (self.count + 1)
        out += b"".join(b"%010d 00000 n \n" % places[n] for n in range(1, self.count + 1))
        out += b"trailer\n<< /Size %d /Root %d 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (self.count + 1, self.catalog, table)
        return bytes(out)


FIXTURES = []


def fixture(name, what, prints=(), carried=(), clear=(), inked=(), filled=0, findings=(), cover=False,
            refused=False, **write):
    """Registers a file. `prints`: words of the page's own content. `carried`:
    words only a field, an annotation or the document's data holds. `clear`:
    places (page, rectangle) where the page prints nothing and a mark is or
    could be drawn. `inked`: places where the page prints, under a mark or
    beside one. The table adds the heading to `prints` where a page has it.
    `filled`: the filled fields the import counts today. `findings`: what the
    import's own list of findings names today. `cover`: Share asks about text
    under a mark today. `refused`: the import refuses the file."""
    def register(make):
        FIXTURES.append((name, what, prints, carried, clear, inked, filled, findings, cover, refused, write, make))
        return make
    return register


def one(rect, page=0):
    return [(page, rect)]


# Fields whose value is not simply on the screen.

@fixture("form-hidden-value", "a text field marked hidden", carried=["HIDDEN VALUE"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "held", "HIDDEN VALUE", "HIDDEN VALUE", F=6)


@fixture("form-print-only-value", "a text field kept off the screen and printed", carried=["PRINT ONLY VALUE"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "held", "PRINT ONLY VALUE", "PRINT ONLY VALUE", F=36)


@fixture("form-screen-only-value", "a text field shown on the screen and not printed", carried=["SCREEN ONLY VALUE"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "held", "SCREEN ONLY VALUE", "SCREEN ONLY VALUE", F=0)


@fixture("form-layer-off", "a field and a text note in a layer that is off", carried=["LAYER OFF VALUE", "LAYER OFF NOTE"],
         clear=[(0, FIELD), (0, SECOND)], filled=1, findings=["annotation-freetext"])
def _(f):
    layer = f.add("<< /Type /OCG /Name (off) >>")
    f.catalog_extra = " /OCProperties << /OCGs [%d 0 R] /D << /OFF [%d 0 R] /Order [%d 0 R] >> >>" % (layer, layer, layer)
    f.text_field(FIELD, "layered", "LAYER OFF VALUE", "LAYER OFF VALUE", OC="%d 0 R" % layer)
    f.annotation("FreeText", SECOND, Contents="(LAYER OFF NOTE)", DA=DA, OC="%d 0 R" % layer,
                 AP="<< /N %d 0 R >>" % f.words(SECOND, "LAYER OFF NOTE"))


# Fields whose stored value and drawing part.

@fixture("form-stored-differs-from-drawn", "a text field that stores one value and draws another",
         carried=["STORED VALUE", "DRAWN VALUE"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "differs", "STORED VALUE", "DRAWN VALUE")


@fixture("form-stale-drawing", "the same, in a form that asks for its drawings to be made again",
         carried=["STORED VALUE", "DRAWN VALUE"], clear=one(FIELD), filled=1, rebuild=True)
def _(f): f.text_field(FIELD, "differs", "STORED VALUE", "DRAWN VALUE")


@fixture("form-no-drawing", "a text field with a value and no drawing", carried=["UNDRAWN VALUE"], clear=one(FIELD), filled=1, rebuild=True)
def _(f): f.text_field(FIELD, "undrawn", "UNDRAWN VALUE")


@fixture("form-drawn-not-stored", "a text field that draws a value and stores none", carried=["DRAWN ALONE"], clear=one(FIELD))
def _(f): f.text_field(FIELD, "drawn", "", "DRAWN ALONE")


@fixture("form-password", "a password field that draws asterisks", carried=["PASSWORD VALUE"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "password", "PASSWORD VALUE", "**************", Ff="8192")


@fixture("form-password-no-drawing", "a password field with no drawing", carried=["PASSWORD VALUE"], clear=one(FIELD), filled=1, rebuild=True)
def _(f): f.text_field(FIELD, "password", "PASSWORD VALUE", Ff="8192")


MASK = "<< /F << /S /JavaScript /JS (event.value = '****' + event.value.slice\\(-4\\);) >> >>"


@fixture("form-masked-by-script", "a number its field's own script masks to the last four digits",
         carried=["7777 0000 4321", "**** 4321"], clear=one(FIELD), filled=1)
def _(f): f.text_field(FIELD, "account", "7777 0000 4321", "**** 4321", AA=MASK)


@fixture("form-script-on-parent", "the same script on the parent of the field's place", carried=["7777 0000 4321"], refused=True)
def _(f):
    parent = f.reserve()
    place = f.field(FIELD, parent=parent, AP="<< /N %d 0 R >>" % f.words(FIELD, "**** 4321"))
    f.set(parent, "<< /FT /Tx /T (account) /V (7777 0000 4321) /DA %s /AA %s /Kids [%d 0 R] >>" % (DA, MASK, place))
    f.fields.append(parent)


@fixture("form-long-value", "a value longer than its field", carried=["LONG VALUE START", "LONG VALUE END"], clear=one((100, 600, 200, 630)), filled=1)
def _(f):
    value = "LONG VALUE START AND THEN MORE WORDS LONG VALUE END"
    f.text_field((100, 600, 200, 630), "long", value, value)


@fixture("form-more-lines-than-fit", "five lines in a field two lines high", carried=["LINE ONE", "LINE FIVE"], clear=one(FIELD), filled=1)
def _(f):
    lines = ["LINE ONE", "LINE TWO", "LINE THREE", "LINE FOUR", "LINE FIVE"]
    f.text_field(FIELD, "lines", "\n".join(lines).replace("\n", "\r"), lines, Ff="4096")


# Boxes, lists and signatures.

TICK, UNTICKED = (100, 600, 124, 624), (100, 500, 124, 524)


@fixture("form-tick-boxes", "one box ticked, one drawn ticked and stored as off", prints=["Condition present", "Second box"],
         carried=["MeaningfulName"], clear=[(0, TICK), (0, UNTICKED)], filled=1)
def _(f):
    f.prints(140, 606, "Condition present")
    f.prints(140, 506, "Second box")
    f.field(TICK, "condition", FT="/Btn", V="/MeaningfulName", AS="/MeaningfulName", AP=f.box_drawings(TICK, "MeaningfulName"))
    f.field(UNTICKED, "second", FT="/Btn", V="/Off", AS="/On", AP=f.box_drawings(UNTICKED, "On"))


CHOICES = [(100, y, 124, y + 24) for y in (600, 550, 500)]


@fixture("form-radio-group", "one group of three buttons, the second chosen; the import counts its three places",
         prints=["Choice 1", "Choice 2", "Choice 3"], clear=[(0, r) for r in CHOICES], filled=3)
def _(f):
    group, places = f.reserve(), []
    for n, rect in enumerate(CHOICES, start=1):
        f.prints(140, rect[1] + 6, "Choice %d" % n)
        places.append(f.field(rect, parent=group, AS="/Opt2" if n == 2 else "/Off", AP=f.box_drawings(rect, "Opt%d" % n)))
    f.set(group, "<< /FT /Btn /Ff 49152 /T (choice) /V /Opt2 /Kids [%s] >>" % " ".join("%d 0 R" % p for p in places))
    f.fields.append(group)


LIST = (100, 480, 340, 530)
OPTIONS = "[[(1)(SINGLE)] [(2)(MARRIED)] [(3)(SEPARATED)]]"


@fixture("form-lists", "a combo box and a list box that store a code and draw a name", carried=["SINGLE", "MARRIED", "SEPARATED"],
         clear=[(0, FIELD), (0, LIST)], filled=2)
def _(f):
    f.field(FIELD, "combo", FT="/Ch", Ff="131072", V="(2)", Opt=OPTIONS, DA=DA, AP="<< /N %d 0 R >>" % f.words(FIELD, "MARRIED"))
    f.field(LIST, "list", FT="/Ch", V="(3)", I="[2]", Opt=OPTIONS, DA=DA, AP="<< /N %d 0 R >>" % f.words(LIST, "SINGLE", "MARRIED", "SEPARATED"))


@fixture("form-signature", "a signature field with a drawing and a made signature", clear=one(FIELD),
         carried=["SIGNED DRAWING", "MADE SIGNER", "MADE REASON", "signer@example.invalid"])
def _(f):
    signature = f.add("<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /adbe.pkcs7.detached /Name (MADE SIGNER) /Reason (MADE REASON) "
                      "/ContactInfo (signer@example.invalid) /ByteRange [0 0 0 0] /Contents <%s> >>" % ("00" * 64))
    f.field(FIELD, "signature", FT="/Sig", V="%d 0 R" % signature, AP="<< /N %d 0 R >>" % f.words(FIELD, "SIGNED DRAWING"))
    f.form_extra = " /SigFlags 3"


# Where a field sits.

@fixture("form-field-over-print", "a filled field on white over printed words", prints=["PRINTED UNDER"], carried=["FIELD ON TOP"],
         inked=one(FIELD), filled=1, findings=["annotation-widget"], cover=True)
def _(f):
    f.prints(104, 610, "PRINTED UNDER")
    f.text_field(FIELD, "ontop", "FIELD ON TOP", "FIELD ON TOP", paper=1)


@fixture("form-black-field-over-print", "an empty black field over printed words", prints=["PRINTED UNDER"], inked=one(FIELD),
         findings=["annotation-widget"], cover=True)
def _(f):
    f.prints(104, 610, "PRINTED UNDER")
    f.text_field(FIELD, "cover", "", MK="<< /BG [0] >>", AP="<< /N %d 0 R >>" % f.solid(FIELD))


@fixture("form-one-field-two-pages", "one field drawn on two pages; the import counts both places", carried=["SHARED VALUE"],
         clear=[(0, FIELD), (1, FIELD)], filled=2, pages=2)
def _(f):
    parent = f.reserve()
    places = [f.field(FIELD, page=n, parent=parent, AP="<< /N %d 0 R >>" % f.words(FIELD, "SHARED VALUE")) for n in (0, 1)]
    f.set(parent, "<< /FT /Tx /T (shared) /V (SHARED VALUE) /DA %s /Kids [%d 0 R %d 0 R] >>" % (DA, *places))
    f.fields.append(parent)


@fixture("form-turned-and-offset", "a field on four pages, each turned another quarter and cut from a larger sheet",
         prints=["Name"], carried=["TURNED VALUE"], clear=[(n, FIELD) for n in range(4)],
         inked=[(n, (98, 636, 140, 654)) for n in range(4)], filled=4,
         pages=4, turns=[0, 90, 180, 270], crop=(50, 60, 562, 740))
def _(f):
    for n in range(4):
        f.prints(100, 640, "Name", page=n)
        f.text_field(FIELD, "name%d" % n, "TURNED VALUE", "TURNED VALUE", page=n)


@fixture("form-labels", "three printed labels, each beside its field", prints=["Holder name", "Date of birth", "Account number"],
         carried=["Quillon Brask", "07/11/1984", "5521 0098 3317 0042"], clear=[(0, FIELD), (0, SECOND), (0, THIRD)], filled=3)
def _(f):
    for rect, label, value in ((FIELD, "Holder name", "Quillon Brask"), (SECOND, "Date of birth", "07/11/1984"),
                               (THIRD, "Account number", "5521 0098 3317 0042")):
        f.prints(rect[0], rect[3] + 6, label)
        f.text_field(rect, label.lower().replace(" ", "_"), value, value)


def picture(f):
    """A page that is one picture: bars of print at two places, no text."""
    f.heading = ""
    wide, high, rows = 612, 792, []
    for row in range(high):
        y = high - 1 - row
        ink = any(r[1] + 6 <= y < r[3] - 6 for r in (FIELD, SECOND))
        rows.append(bytes(0 if ink and 110 <= x < 330 and (x // 6) % 2 else 255 for x in range(wide)))
    data = bytearray()
    for row in rows:  # RunLengthDecode: runs of one byte, so no compressor is involved
        at = 0
        while at < wide:
            run = at
            while run < wide and row[run] == row[at] and run - at < 128:
                run += 1
            data += bytes([257 - (run - at), row[at]]) if run - at > 1 else bytes([0, row[at]])
            at = run
    image = f.stream("/Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /DeviceGray /BitsPerComponent 8 "
                     "/Filter /RunLengthDecode" % (wide, high), bytes(data) + b"\x80")
    f.xobjects = " /XObject << /Scan %d 0 R >>" % image
    f.content[0] += "q %d 0 0 %d 0 0 cm /Scan Do Q\n" % (W, H)


@fixture("form-on-a-scan", "a filled field over a clear place of a scanned page", carried=["VALUE ON A SCAN"], clear=one(THIRD), filled=1)
def _(f):
    picture(f)
    f.text_field(THIRD, "scan", "VALUE ON A SCAN", "VALUE ON A SCAN")


@fixture("cover-on-a-scan", "a black square and a strike-out over the print of a scanned page", inked=[(0, FIELD), (0, SECOND)],
         findings=["annotation-square", "annotation-strikeout"], cover=True, form=False)
def _(f):
    picture(f)
    f.annotation("Square", FIELD, C="[0]", IC="[0]", AP="<< /N %d 0 R >>" % f.solid(FIELD))
    f.annotation("StrikeOut", SECOND, C="[0]", QuadPoints=corners(SECOND),
                 AP="<< /N %d 0 R >>" % f.drawing(SECOND, "0 g 0 13 240 4 re f"))


# Annotations that are not fields, and data beside the page.

def corners(rect):
    x0, y0, x1, y1 = rect
    return "[%d %d %d %d %d %d %d %d]" % (x0, y1, x1, y1, x0, y0, x1, y0)


STAMP, INK, NOTE = (100, 300, 340, 330), (100, 200, 340, 230), (400, 600, 424, 624)


@fixture("notes-and-markup", "a text box, a highlight, a stamp, a pen stroke, a note with its text, a link", form=False, cover=True,
         prints=["UNDER THE TEXT BOX", "UNDER THE HIGHLIGHT", "UNDER THE PEN"],
         carried=["TEXT BOX WORDS", "HIGHLIGHT COMMENT", "APPROVED STAMP", "NOTE WORDS"],
         inked=[(0, FIELD), (0, SECOND), (0, INK)], clear=[(0, STAMP), (0, NOTE)],
         findings=["annotation-" + kind for kind in ("freetext", "highlight", "stamp", "ink", "text", "link")])
def _(f):
    f.prints(104, 610, "UNDER THE TEXT BOX")
    f.prints(104, 510, "UNDER THE HIGHLIGHT")
    f.prints(104, 210, "UNDER THE PEN")
    f.annotation("FreeText", FIELD, Contents="(TEXT BOX WORDS)", DA=DA, AP="<< /N %d 0 R >>" % f.words(FIELD, "TEXT BOX WORDS", paper=1))
    f.annotation("Highlight", SECOND, C="[1 1 0]", QuadPoints=corners(SECOND), Contents="(HIGHLIGHT COMMENT)",
                 AP="<< /N %d 0 R >>" % f.solid(SECOND, 0.2))
    f.annotation("Stamp", STAMP, Name="/Approved", AP="<< /N %d 0 R >>" % f.words(STAMP, "APPROVED STAMP"))
    f.annotation("Ink", INK, C="[0]", InkList="[[100 215 340 215]]", AP="<< /N %d 0 R >>" % f.drawing(INK, "0 G 20 w 0 15 m 240 15 l S"))
    f.annotation("Text", NOTE, C="[1 1 0]", Contents="(NOTE WORDS)", AP="<< /N %d 0 R >>" % f.solid(NOTE, 0.2))
    f.annotation("Link", THIRD, Border="[0 0 0]", A="<< /S /URI /URI (http://link.invalid/) >>")


@fixture("unapplied-redaction-mark", "another tool's redaction mark that was never applied", prints=["UNDER THE MARK"], carried=["OVERLAY WORDS"],
         inked=one(FIELD), findings=["annotation-redact"], cover=True, form=False)
def _(f):
    f.prints(104, 610, "UNDER THE MARK")
    f.annotation("Redact", FIELD, QuadPoints=corners(FIELD), IC="[0 0 0]", OverlayText="(OVERLAY WORDS)", DA=DA,
                 AP="<< /N %d 0 R >>" % f.solid(FIELD))


def attached(f, words):
    data = f.stream("/Type /EmbeddedFile", words)
    return f.add("<< /Type /Filespec /F (held.txt) /UF (held.txt) /EF << /F %d 0 R >> >>" % data)


@fixture("file-attached-to-document", "a file in the document's list of attachments", prints=["See the attachment"], carried=["ATTACHED WORDS", "held.txt"],
         findings=["document-form-data-or-attachments"], form=False)
def _(f):
    f.prints(100, 610, "See the attachment")
    f.catalog_extra = " /Names << /EmbeddedFiles << /Names [(held.txt) %d 0 R] >> >>" % attached(f, "ATTACHED WORDS")


@fixture("file-attached-as-annotation", "a file held by an annotation on the page", prints=["See the attachment"], carried=["ATTACHED WORDS", "held.txt"],
         clear=one(NOTE), findings=["annotation-fileattachment"], form=False)
def _(f):
    f.prints(100, 610, "See the attachment")
    f.annotation("FileAttachment", NOTE, Name="/Paperclip", FS="%d 0 R" % attached(f, "ATTACHED WORDS"), AP="<< /N %d 0 R >>" % f.solid(NOTE, 0.2))


@fixture("form-data-beside-the-field", "a field and form data (XFA) that holds another value", carried=["FIELD VALUE", "FORM DATA VALUE"],
         clear=one(FIELD), filled=1, findings=["document-form-data-or-attachments"])
def _(f):
    f.text_field(FIELD, "form1[0].field1[0]", "FIELD VALUE", "FIELD VALUE")
    template = ('<template xmlns="http://www.xfa.org/schema/xfa-template/3.0/"><subform name="form1"><field name="field1"/></subform></template>')
    data = ('<xfa:datasets xmlns:xfa="http://www.xfa.org/schema/xfa-data/1.0/"><xfa:data><form1><field1>FORM DATA VALUE</field1></form1>'
            '</xfa:data></xfa:datasets>')
    parts = [("xdp:xdp", '<xdp:xdp xmlns:xdp="http://ns.adobe.com/xdp/">'), ("template", template), ("datasets", data), ("/xdp:xdp", "</xdp:xdp>")]
    f.form_extra = " /XFA [%s]" % " ".join("(%s) %d 0 R" % (name, f.stream("", part)) for name, part in parts)


@fixture("form-old-value-in-earlier-save", "a value replaced by a later save; the first is still in the file", carried=["EARLIER VALUE", "LATER VALUE"],
         clear=one(FIELD), filled=1, later=True)
def _(f): f.text_field(FIELD, "saved", "EARLIER VALUE", "EARLIER VALUE")


def saved_again(first, f):
    """Appends the save that replaces the field's value, as an editor does."""
    drawing, number = f.count + 1, f.fields[0]
    words = f.words(FIELD, "LATER VALUE")
    assert words == drawing
    field = f.objects[number].replace(b"(EARLIER VALUE)", b"(LATER VALUE)")
    at = field.index(b"/AP << /N ")
    field = field[:at] + b"/AP << /N %d 0 R >> >>" % drawing
    out, places = bytearray(first), []
    for n, body in ((number, field), (drawing, f.objects[drawing])):
        places.append((n, len(out)))
        out += b"%d 0 obj\n%s\nendobj\n" % (n, body)
    table, before = len(out), first.rindex(b"startxref\n") + len(b"startxref\n")
    out += b"xref\n" + b"".join(b"%d 1\n%010d 00000 n \n" % place for place in places)
    out += b"trailer\n<< /Size %d /Root %d 0 R /Prev %s >>\nstartxref\n%d\n%%%%EOF\n" % (
        f.count + 1, f.catalog, first[before:].split(b"\n")[0], table)
    return bytes(out)


def build():
    files, table = {}, []
    for name, what, prints, carried, clear, inked, filled, findings, cover, refused, write, make in FIXTURES:
        layout = {k: write[k] for k in ("pages", "crop", "turns") if k in write}
        f = File(**layout)
        make(f)
        data = f.body(form=write.get("form", True), rebuild=write.get("rebuild", False))
        if write.get("later"):
            data = saved_again(data, f)
        files[name + ".pdf"] = data
        table.append({"file": name, "what": what, "prints": ([f.heading] if f.heading else []) + list(prints), "carried": list(carried),
                      "clear": [{"page": p, "rect": list(r)} for p, r in clear], "inked": [{"page": p, "rect": list(r)} for p, r in inked],
                      "filledFieldsCounted": filled, "importFindings": sorted(findings), "shareAsksAboutACover": cover, "refusedAtImport": refused,
                      "sha256": hashlib.sha256(data).hexdigest()})
    files["forms.json"] = (json.dumps(table, indent=1, ensure_ascii=True) + "\n").encode("ascii")
    return files


def main():
    files = build()
    if "--check" in sys.argv[1:]:
        held = {n for n in os.listdir(OUT) if n != "README.md"} if os.path.isdir(OUT) else set()
        wrong = sorted(held ^ set(files)) + sorted(n for n in held & set(files) if open(os.path.join(OUT, n), "rb").read() != files[n])
        print("form fixtures: %d files, %s" % (len(files), "as generated" if not wrong else "differing: " + ", ".join(wrong)))
        return 1 if wrong else 0
    os.makedirs(OUT, exist_ok=True)
    for name, data in files.items():
        with open(os.path.join(OUT, name), "wb") as out:
            out.write(data)
    print("form fixtures: wrote %d files" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
