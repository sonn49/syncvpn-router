#!/usr/bin/env python3
"""Шрифт слова логотипа для страниц роутера: Unbounded 500, только буквы «syncvpn», woff2 в base64.

Страница роутера открывается с 192.168.x.x: шрифты syncvpn.net без CORS туда не грузятся, а роутер может
быть без интернета — поэтому семь букв вшиты прямо в ui/app.css (~2 КБ). Источник — шрифт лендинга
(landing/public/static/fonts/unbounded-latin.woff2, переменный, вес 200–900).

    pip install fonttools brotli
    python router/tools/build_wordmark.py      # переписывает блок @font-face в router/ui/app.css
"""
import base64, io, pathlib, re

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

REPO = pathlib.Path(__file__).resolve().parents[2]
SRC = REPO / "landing" / "public" / "static" / "fonts" / "unbounded-latin.woff2"
CSS = REPO / "router" / "ui" / "app.css"
TEXT = "syncvpn"

font = instancer.instantiateVariableFont(TTFont(SRC), {"wght": 500})
opts = subset.Options()
opts.flavor = "woff2"
opts.layout_features = ["kern", "liga"]
opts.name_IDs = []
opts.notdef_outline = False
sub = subset.Subsetter(opts)
sub.populate(text=TEXT)
sub.subset(font)
buf = io.BytesIO()
font.flavor = "woff2"
font.save(buf)
b64 = base64.b64encode(buf.getvalue()).decode()

face = ('/*WORDMARK*/@font-face { font-family: "SV Wordmark"; font-weight: 500; font-display: block;\n'
        f'  src: url(data:font/woff2;base64,{b64}) format("woff2"); }}/*/WORDMARK*/')
css = CSS.read_text(encoding="utf-8")
css, n = re.subn(r"/\*WORDMARK\*/.*?/\*/WORDMARK\*/", lambda m: face, css, flags=re.S)
if n != 1:
    raise SystemExit("в app.css нет блока /*WORDMARK*/ … /*/WORDMARK*/")
CSS.write_text(css, encoding="utf-8", newline="\n")
print(f"app.css: шрифт слова {len(buf.getvalue())} байт")
