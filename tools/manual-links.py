#!/usr/bin/env python3
"""Repair the links Doxygen leaves as written in the built manual.

The pages under a library's documentation/ link the way GitHub needs: to a
section of another page (`zstd.md#flushing`), to a source file, or to a
folder. Doxygen follows a link to a whole page and copies the others into the
HTML unchanged, where they lead nowhere. This rewrites each of those:

  - a Markdown page that is in the manual becomes that page, and its section;
  - anything else that exists in the library becomes its address on GitHub.

A link whose target does not exist is left alone and reported. So is a section
that is not on the page, after the link has been pointed at the page itself.

    manual-links.py ROOT SUITE        ROOT holds libs/ and docs/html/

Exit status is 0 however many links are reported: a bad link in a library's
page is that library's to fix, and must not stop the manual from being built.
"""
import html
import os
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
suite = pathlib.Path(sys.argv[2])
out = root / "docs" / "html"

repositories = {}
for line in (suite / "libraries.txt").read_text().splitlines():
    fields = line.split()
    if len(fields) >= 3 and not line.startswith("#"):
        repositories[fields[0]] = (re.sub(r"\.git$", "", fields[1]), fields[2])


def page_id(path):
    """The name Doxygen gives the page made from a Markdown file."""
    first = path.read_text(errors="replace").split("\n", 1)[0]
    named = (re.match(r"@page\s+(\S+)", first)
             or re.match(r"#\s.*\{#([^}\s]+)\}\s*$", first))
    if named:
        return named.group(1)
    stem = str(path.relative_to(root))[:-len(".md")]
    return "md_" + stem.replace("_", "__").replace("/", "_2")


# Each Markdown file in the manual, and the HTML page it became.
pages = {}
for lib in repositories:
    base = root / "libs" / lib
    files = sorted((base / "documentation").rglob("*.md"))
    for path in files + [base / "CONTRIBUTING.md"]:
        if path.is_file():
            name = page_id(path) + ".html"
            if (out / name).is_file():
                pages[path] = name
    # The README is folded into the library's own page.
    manual = suite / "manual" / f"{lib}.md"
    if manual.is_file():
        named = re.match(r"@page\s+(\S+)", manual.read_text())
        if named and (out / f"{named.group(1)}.html").is_file():
            pages[base / "README.md"] = f"{named.group(1)}.html"

anchors = {}


def find_anchor(name, anchor):
    """The id a section has on its page, or None.

    A section name is unique in one file and not in the whole manual, so
    Doxygen numbers the repeats: a second page's "Flushing" is flushing-1.
    """
    if name not in anchors:
        text = (out / name).read_text(errors="replace")
        anchors[name] = set(re.findall(r'\b(?:id|name)="([^"]+)"', text))
    if anchor in anchors[name]:
        return anchor
    numbered = re.compile(re.escape(anchor) + r"-(\d+)")
    found = [m for m in map(numbered.fullmatch, anchors[name]) if m]
    return min(found, key=lambda m: int(m.group(1))).group(0) if found else None


href = re.compile(r'(<a\b[^>]*?\bhref=")([^"]+)(")')
repaired = 0
reported = []

for source, name in pages.items():
    lib = source.relative_to(root / "libs").parts[0]
    base = root / "libs" / lib

    def repair(match):
        global repaired
        link = html.unescape(match.group(2))
        if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:|//|#", link):
            return match.group(0)
        target, _, anchor = link.partition("#")
        if (out / target).is_file():
            return match.group(0)
        path = pathlib.Path(os.path.normpath(source.parent / target))
        if path in pages:
            new = pages[path]
            section = find_anchor(new, anchor) if anchor else None
            if section:
                new += "#" + section
            elif anchor:
                reported.append(f"{source.relative_to(root)}: no section: {link}")
        elif path.exists() and base in path.parents:
            url, branch = repositories[lib]
            kind = "tree" if path.is_dir() else "blob"
            new = f"{url}/{kind}/{branch}/{path.relative_to(base)}"
            if anchor:
                new += "#" + anchor
        else:
            reported.append(f"{source.relative_to(root)}: no target: {link}")
            return match.group(0)
        repaired += 1
        return match.group(1) + html.escape(new, quote=True) + match.group(3)

    page = out / name
    before = page.read_text(errors="replace")
    after = href.sub(repair, before)
    if after != before:
        page.write_text(after)

for line in sorted(set(reported)):
    print("manual-links: " + line, file=sys.stderr)
print(f"manual-links: {len(pages)} pages, {repaired} links repaired, "
      f"{len(set(reported))} reported")
if not pages:
    raise SystemExit("manual-links: no pages were found, so nothing was checked")
