"""Check the public module links after running dub build --build=docs at the repo root."""

from html.parser import HTMLParser
from pathlib import Path


class IndexLinks(HTMLParser):
    def __init__(self):
        super().__init__()
        self.hrefs = set()

    def handle_starttag(self, tag, attrs):
        if tag == "a":
            self.hrefs.add(dict(attrs).get("href"))


index = Path("docs/package.html")
links = IndexLinks()
links.feed(index.read_text(encoding="utf-8"))
links.close()

for module in ("compile", "input", "model", "result"):
    page = index.with_name(f"{module}.html")
    if page.name not in links.hrefs:
        raise SystemExit(f"{index} is missing the link to {page.name}")
    if not page.is_file() or page.stat().st_size == 0:
        raise SystemExit(f"The link to {page.name} points to a missing or empty page")
