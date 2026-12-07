#!/usr/bin/env python3
"""Turn storytime.json into an Origami depth record and carry it inside the EPUB.

Usage:
  python3 make_depth_record.py odyssey.epub "../Odyssey in Space/Resources/storytime.json" \
      odyssey-depth.json [odyssey-depth.epub]

storytime.json names paragraphs by their positional address ("8C") and books by
number. Addresses renumber when text is inserted above them (profile §6.2), so the
record names each element by its stable id (the `id` of its <p> or <h3>) and keeps
the address beside it only for people. Books become section-scoped assignments on
their headings. See ORIGAMI-DEPTH-RECORD.md in the Origami Text repository.

Given a fourth argument, writes a copy of the EPUB with depth.json at its root and
a <link rel="record" properties="origami:depth"> in the package document.
"""
import json
import re
import sys
import zipfile
from datetime import datetime, timezone

epub_path, storytime_path, out_path = sys.argv[1:4]
epub_out = sys.argv[4] if len(sys.argv) > 4 else None

source = zipfile.ZipFile(epub_path)
paper = source.read("content/paper.html").decode("utf-8")
opf = source.read("package.opf").decode("utf-8")
identifier = re.search(r"<dc:identifier[^>]*>([^<]+)</dc:identifier>", opf).group(1)

# Every addressed element: address -> (id, tag, text)
elements = {}
for match in re.finditer(r'<(p|h[1-6]) id="([^"]+)" data-origami-address="([^"]+)">(.*?)</\1>', paper, re.S):
    tag, element_id, address, inner = match.groups()
    elements[address] = (element_id, tag, re.sub(r"<[^>]+>", "", inner).strip())

# Book number -> heading element ("BOOK IX" is Book 9).
romans = {}
for address, (element_id, tag, text) in elements.items():
    found = re.fullmatch(r"BOOK ([IVXL]+)", text)
    if found and tag.startswith("h"):
        roman = found.group(1)
        value, last = 0, 0
        for char in reversed(roman):
            digit = {"I": 1, "V": 5, "X": 10, "L": 50}[char]
            value = value - digit if digit < last else value + digit
            last = max(last, digit)
        romans[value] = (element_id, address)

story = json.load(open(storytime_path))
assignments = []
for number, layer in sorted(story["bookDefaults"].items(), key=lambda item: int(item[0])):
    element_id, address = romans[int(number)]
    assignments.append({"ref": element_id, "address": address, "scope": "section", "layer": layer})

missing = []
for passage in story["passages"]:
    if passage["address"] not in elements:
        missing.append(passage["address"])
        continue
    entry = {"ref": elements[passage["address"]][0], "address": passage["address"], "layer": passage["era"]}
    if passage.get("splits"):
        entry["splits"] = [{"at": split["at"], "layer": split["era"]} for split in passage["splits"]]
    if passage.get("note"):
        entry["note"] = passage["note"]
    assignments.append(entry)

record = {
    "format": "origami-depth",
    "version": "1.0",
    "describes": identifier,
    "generator": "Odyssey in Space make_depth_record.py",
    "created": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "about": story.get("about", ""),
    "axis": {
        "name": "Story time",
        "behind": "Earlier in the story",
        "front": "Later in the story",
    },
    "spread": 1.0,
    "layers": [
        {"id": era["id"], "label": era["label"], "detail": era["detail"],
         "position": era["position"], "color": era["color"]}
        for era in story["eras"]
    ],
    "default": story["defaultEra"],
    "assignments": assignments,
}
json.dump(record, open(out_path, "w"), ensure_ascii=False, indent=1)
print(f"{len(assignments)} assignments ({len(story['bookDefaults'])} sections), missing: {missing}")

if epub_out:
    link = ('<link rel="record" href="depth.json" media-type="application/json" '
            'properties="origami:depth"/>')
    new_opf = re.sub(r'\s*<link rel="record" href="depth.json"[^>]*/>', "", opf)
    new_opf = new_opf.replace("</metadata>", link + "\n</metadata>", 1)
    with zipfile.ZipFile(epub_out, "w") as target:
        # mimetype first and stored, as EPUB requires.
        target.writestr(zipfile.ZipInfo("mimetype"), source.read("mimetype"), compress_type=zipfile.ZIP_STORED)
        for info in source.infolist():
            if info.filename in ("mimetype", "depth.json"):
                continue
            data = new_opf.encode("utf-8") if info.filename == "package.opf" else source.read(info.filename)
            target.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
        target.writestr("depth.json", json.dumps(record, ensure_ascii=False, indent=1).encode("utf-8"),
                        compress_type=zipfile.ZIP_DEFLATED)
    print("wrote", epub_out)
