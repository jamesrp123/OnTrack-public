"""Index figure and table citations in the verified offline guideline PDFs."""

import bisect
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
import hashlib
import json
from pathlib import Path
import re
import unicodedata
from urllib.parse import parse_qs

import pymupdf

ROOT = Path(__file__).resolve().parents[1]
REFERENCE = re.compile(r"\b(figure|table)\s+(\d+[a-z]?)\b", re.I)
CAPTION = re.compile(r"^(FIGURE|TABLE)\s+(\d+[A-Z]?)(?:\s*[.:]\s*|\s+|$)")


def clean(text):
    return " ".join(unicodedata.normalize("NFKC", text).split())


def reading_order(page_index, x, y):
    return page_index, x >= 0.49, y


def captions(page):
    flags = pymupdf.TEXTFLAGS_DICT & ~pymupdf.TEXT_PRESERVE_IMAGES
    for block in page.get_text("dict", flags=flags)["blocks"]:
        lines = block["lines"]
        text = [clean("".join(span["text"] for span in line["spans"])) for line in lines]
        hit = CAPTION.match(text[0])
        if not hit:
            continue
        label = f"{hit[1].title()} {hit[2]}"
        title = clean(text[0][hit.end():] or " ".join(text[1:]))
        if title.lower().startswith(("continued", "(continued")):
            continue
        x0, y0, x1, y1 = block["bbox"]
        width, height = page.cropbox.width, page.cropbox.height
        yield label, {
            "title": title,
            "location": {
                "page": page.number + 1,
                "heading": [round(v, 6) for v in (
                    x0 / width, y0 / height, x1 / width, y1 / height,
                )],
            },
        }


def index_document(doc, section_locations):
    starts = sorted((reading_order(loc["page"] - 1, *loc["heading"][:2]), section_id)
                    for section_id, loc in section_locations.items())
    positions = [position for position, _ in starts]
    found = {}
    references = defaultdict(dict)
    page_captions = {}
    named_pages = {name: details.get("page") for name, details in doc.resolve_names().items()}
    for page in doc:
        text = None
        for rect, destination in internal_links(page, named_pages):
            # A rect can include trailing punctuation, or split a citation over two lines.
            if text is None:
                text = page.get_textpage()
            citation = clean(page.get_textbox(rect + (-1, -1, 1, 1), textpage=text))
            match = REFERENCE.fullmatch(citation.strip("().,;[] "))
            if not match:
                continue
            label = f"{match[1].title()} {match[2].upper()}"
            if destination not in page_captions:
                page_captions[destination] = dict(captions(doc[destination]))
            caption = page_captions[destination].get(label)
            if caption is None:
                continue
            position = reading_order(page.number, rect.x0 / page.cropbox.width, rect.y0 / page.cropbox.height)
            index = bisect.bisect_right(positions, position) - 1
            if index < 0:
                continue
            section_id = starts[index][1]
            visual_id = f"{label}/p{destination + 1}"
            found[visual_id] = {"id": visual_id, "label": label, **caption}
            references[section_id][visual_id] = None
    return {"visuals": found, "sections": {key: list(ids) for key, ids in references.items()}}


def internal_links(page, named_pages):
    link = page.first_link
    while link is not None:
        uri = link.uri
        if not link.is_external and uri:
            name = parse_qs(uri[1:]).get("nameddest", [""])[0] if uri.startswith("#") else ""
            if not re.fullmatch(r"bib\d+[a-z]?", name, re.I):
                if name:
                    destination = named_pages.get(name)
                else:
                    dest = link.dest
                    destination = dest.page if dest.kind == pymupdf.LINK_GOTO else None
                if isinstance(destination, int) and 0 <= destination < len(page.parent):
                    yield link.rect, destination
        link = link.next


def index_edition(title, digest, locations):
    pdf = ROOT / "App/GuidelinePDFs" / (title + ".pdf")
    with pdf.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
            raise ValueError(f"Changed guideline edition: {title}")
    with pymupdf.open(pdf) as doc:
        return index_document(doc, locations)


def main():
    expected = json.loads((ROOT / "Tools/guideline-pdf-hashes.json").read_text())
    sections = json.loads((ROOT / "App/guideline-sections.json").read_text())
    with ProcessPoolExecutor(max_workers=6) as pool:
        editions = {
            title: pool.submit(index_edition, title, digest, {
                key: value for key, value in sections.items() if key.startswith(title + "/")
            })
            for title, digest in expected.items()
        }
        index = {title: result.result() for title, result in editions.items()}
    acs = index["2025 Acute Coronary Syndromes"]
    acs_ids = acs["sections"].get("2025 Acute Coronary Syndromes/2.1", [])
    if set(acs_ids) != {"Figure 1/p11", "Figure 2/p12", "Table 3/p11", "Table 4/p13"}:
        raise SystemExit("ACS 2.1 figure and table links did not match the verified source.")
    (ROOT / "Shared/guideline-visuals.json").write_text(
        json.dumps(index, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n"
    )
    print(f"Indexed {sum(len(row['visuals']) for row in index.values())} linked figures and tables "
          f"across {sum(len(row['sections']) for row in index.values())} cited sections.")


if __name__ == "__main__":
    main()
