#!/usr/bin/env python3
"""Build OfficeEditorialSigns-Regular.ttf: signs of text editions that no other bundled font has.

    pip install fonttools
    python3 tool/fonts/build_signs_font.py GentiumPlus-Regular.ttf

The brackets and the signs of the New Testament editions come from Gentium Plus, which has the Open Font License and
reserves its name, so the result has another one. Paragraphos and tricolon are drawn here from its full stop and dash.
"""
import sys
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

FAMILY = "Office Editorial Signs"
OUT = Path(__file__).parents[2] / "packages/quds_office_editor/fonts/OfficeEditorialSigns-Regular.ttf"
COPIED = [0x27E6, 0x27E7, 0x27E8, 0x27E9, *range(0x2E00, 0x2E0E), 0x2E13]
PARAGRAPHOS, TRICOLON = 0x2E0F, 0x205D


def main():
    source = TTFont(sys.argv[1])
    cmap, glyphs = source.getBestCmap(), source.getGlyphSet()
    drawn, widths, codes = {}, {}, {}

    def add(code, width, *parts):
        name = "space" if code == 0x20 else f"uni{code:04X}"
        pen = TTGlyphPen(None)
        for glyph, matrix in parts:
            flat = DecomposingRecordingPen(glyphs)
            glyphs[glyph].draw(flat)
            flat.replay(TransformPen(pen, matrix))
        drawn[name], widths[name], codes[code] = pen.glyph(), width, name

    add(0x20, glyphs[cmap[0x20]].width)
    for code in COPIED:
        if code in cmap:
            add(code, glyphs[cmap[code]].width, (cmap[code], (1, 0, 0, 1, 0, 0)))
    dot, dash = cmap[0x2E], cmap[0x2014]
    add(TRICOLON, glyphs[dot].width, *((dot, (1, 0, 0, 1, 0, y)) for y in (0, 480, 960)))
    # A dash on the line, as it stands below the start of a line of verse or a change of speaker.
    add(PARAGRAPHOS, glyphs[dash].width, (dash, (1, 0, 0, 1, 0, -512)))

    order = [".notdef", *drawn]
    box = TTGlyphPen(None)
    for points in ([(100, 0), (100, 1400), (900, 1400), (900, 0)], [(200, 100), (800, 100), (800, 1300), (200, 1300)]):
        box.moveTo(points[0])
        for point in points[1:]:
            box.lineTo(point)
        box.closePath()
    drawn[".notdef"], widths[".notdef"] = box.glyph(), 1000

    fb = FontBuilder(source["head"].unitsPerEm, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap(codes)
    fb.setupGlyf(drawn)
    glyf = fb.font["glyf"]
    fb.setupHorizontalMetrics({n: (widths[n], getattr(glyf[n], "xMin", 0) or 0) for n in order})
    # The height of a line is that of Liberation Serif, so that a sign does not move the lines around it.
    fb.setupHorizontalHeader(ascent=1825, descent=-443, lineGap=87)
    fb.setupNameTable({
        "copyright": source["name"].getDebugName(0) + "; changed for " + FAMILY,
        "familyName": FAMILY,
        "styleName": "Regular",
        "uniqueFontIdentifier": FAMILY + " Regular 1.0",
        "fullName": FAMILY,
        "version": "Version 1.0",
        "psName": "OfficeEditorialSigns-Regular",
        "licenseDescription": "This Font Software is licensed under the SIL Open Font License, Version 1.1.",
        "licenseInfoURL": "https://openfontlicense.org",
    }, mac=False)
    fb.setupOS2(sTypoAscender=1825, sTypoDescender=-443, sTypoLineGap=87, usWinAscent=1825, usWinDescent=443,
                sxHeight=930, sCapHeight=1341, usWeightClass=400, fsType=0)
    fb.setupPost()
    fb.font["head"].created = fb.font["head"].modified = source["head"].modified  # the same file every time
    fb.font.recalcTimestamp = False
    fb.save(OUT)
    print(f"{OUT.name}: {OUT.stat().st_size:,} bytes, {''.join(map(chr, sorted(codes)))}")


if __name__ == "__main__":
    main()
