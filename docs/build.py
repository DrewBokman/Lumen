"""Copies wiki/ into docs/build/ for MkDocs, so the wiki and the GitHub Pages
site are written once. Run from anywhere: python docs/build.py"""

import pathlib
import re
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
WIKI = ROOT / "wiki"
OUT = ROOT / "docs" / "build"
ASSETS = ROOT / "docs" / "assets"

pages = {p.stem for p in WIKI.glob("*.md") if not p.stem.startswith("_")}


def site_name(stem: str) -> str:
    return "index.md" if stem == "Home" else stem + ".md"


def convert(text: str) -> str:
    # Wiki links name a page without ".md": [text](Getting-Started#anchor).
    def link(match):
        page, anchor = match.group(1), match.group(2) or ""
        return f"]({site_name(page)}{anchor})" if page in pages else match.group(0)

    text = re.sub(r"\]\(([A-Za-z0-9-]+)(#[^)]*)?\)", link, text)
    # Let Markdown inside these HTML blocks render, as it does on GitHub.
    text = re.sub(r"<(div|details)(\s[^>]*)?>", lambda m: f"<{m.group(1)}{m.group(2) or ''} markdown>", text)
    text = text.replace("<summary><b>", "<summary>").replace("</b></summary>", "</summary>")
    return text


shutil.rmtree(OUT, ignore_errors=True)
OUT.mkdir(parents=True)
for stem in sorted(pages):
    source = (WIKI / f"{stem}.md").read_text(encoding="utf-8")
    (OUT / site_name(stem)).write_text(convert(source), encoding="utf-8")
shutil.copytree(ASSETS, OUT / "assets")
print(f"Wrote {len(pages)} pages to {OUT.relative_to(ROOT)}")
