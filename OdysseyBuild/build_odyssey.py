#!/usr/bin/env python3
"""Extract the 24 books of Butler's Odyssey from the Author EPUB into odyssey.json.

Usage: python3 build_odyssey.py odyssey.epub "../Odyssey in Space/Resources/odyssey.json"

Paragraph addresses (data-origami-address, e.g. "8C") are kept so that
storytime.json can refer to them. Endnote markers and Butler's footnotes are dropped.
"""
import html
import json
import re
import sys
import zipfile

epub, out = sys.argv[1], sys.argv[2]
source = zipfile.ZipFile(epub).read("content/paper.html").decode("utf-8")
start = source.find(">BOOK I<")
body = source[source.rfind("<h3", 0, start):source.find("<script", start)]

books = []
pattern = r'<h3 id="[^"]+" data-origami-address="(\d+)">(BOOK [IVXL]+)</h3>(.*?)(?=<h3 |$)'
for number, match in enumerate(re.finditer(pattern, body, re.S), 1):
    paragraphs = []
    for p in re.finditer(r'<p id="[^"]+" data-origami-address="([^"]+)">(.*?)</p>', match.group(3), re.S):
        text = re.sub(r'<a [^>]*doc-noteref[^>]*>.*?</a>', "", p.group(2))
        text = html.unescape(re.sub(r"<[^>]+>", "", text)).strip()
        if text.startswith("FOOTNOTES"):
            break
        if text:
            paragraphs.append({"address": p.group(1), "text": text})
    books.append({
        "number": number,
        "title": match.group(2).title(),
        "roman": match.group(2).split()[1],
        "argument": paragraphs[0]["text"],
        "paragraphs": paragraphs[1:],
    })

json.dump({
    "title": "The Odyssey",
    "translator": "Samuel Butler",
    "year": 1900,
    "source": "Project Gutenberg, via Author (NOTE The Odyssey, FTL Test)",
    "books": books,
}, open(out, "w"), ensure_ascii=False)
print(len(books), "books,", sum(len(b["paragraphs"]) for b in books), "paragraphs")
