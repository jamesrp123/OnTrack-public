"""Index selected ACC expert consensus PDFs from the owner's local reference library."""

import hashlib
import json
from pathlib import Path
import re

import pymupdf

from index_guideline_visuals import clean, index_document

ROOT = Path(__file__).resolve().parents[1]
LIBRARY = Path.home() / "Documents/ACC/Expert Consensus"
# Document title, existing topic, clinical section prefixes from the printed contents.
DOCUMENTS = [
    ("2025 Evaluation and Management of Cardiogenic Shock", "Acute coronary syndromes",
     ("2.2", "3", "4")),
    ("2022 Evaluation and Disposition of Acute Chest Pain in the Emergency Department", "Chronic coronary disease",
     ("3.1", "4", "5")),
    ("2024 Patients Hospitalized With Heart Failure (Focused Update)", "Heart failure", ("2",)),
    ("2024 Treatment of Heart Failure With Reduced Ejection Fraction", "Heart failure", ("2.2", "3", "4")),
    ("2026 Management of Heart Failure With Preserved Ejection Fraction", "Heart failure", ("2.2", "3", "4", "5")),
    ("2024 Diagnosis and Management of Myocarditis", "Cardiomyopathy", ("2.2", "3", "4")),
    ("2025 Diagnosis and Management of Pericarditis", "Cardiomyopathy", ("2.2", "3", "4")),
    ("2025 Transthyretin Cardiac Amyloidosis Evaluation and Management", "Cardiomyopathy",
     ("2.2", "3", "4.1", "4.2")),
]
NUMBERED = re.compile(r"^(\d+(?:\.\d+)*)\.\s+(.+)")
EXCLUDE = re.compile(r"^(summary|conclusions?|knowledge gaps and future directions)$", re.I)


def anchor(page, number, title):
    """Verify the actual numbered heading on the bookmarked page."""
    flags = pymupdf.TEXTFLAGS_DICT & ~pymupdf.TEXT_PRESERVE_IMAGES
    target = re.findall(r"\w+", title.casefold())[:4]
    for block in page.get_text("dict", flags=flags)["blocks"]:
        lines = block["lines"]
        for i, line in enumerate(lines):
            label = clean("".join(span["text"] for span in line["spans"]))
            if not label.startswith(number + "."):
                continue
            text = clean(" ".join("".join(span["text"] for span in row["spans"]) for row in lines[i:i + 3]))
            actual = re.findall(r"\w+", text[len(number) + 1:].casefold())
            line_words = re.findall(r"\w+", label[len(number) + 1:].casefold())
            matches = actual[:len(target)] == target
            # Some two-line display headings are encoded as separate PDF text blocks.
            matches |= len(line_words) >= 2 and len(line_words) < len(target) and \
                line_words == target[:len(line_words)] and label.upper() == label
            if matches:
                x0, y0, x1, y1 = line["bbox"]
                return dict(page=page.number + 1, heading=[round(value, 6) for value in (
                    x0 / page.cropbox.width, y0 / page.cropbox.height,
                    x1 / page.cropbox.width, y1 / page.cropbox.height)])
    return None


def main():
    rows, locations, visuals, hashes = [], {}, {}, {}
    for title, topic, prefixes in DOCUMENTS:
        paths = list(LIBRARY.rglob(title + ".pdf"))
        if len(paths) != 1:
            raise ValueError(f"Expected one local edition: {title}")
        path = paths[0]
        hashes[title] = hashlib.sha256(path.read_bytes()).hexdigest()
        anchors = {}
        with pymupdf.open(path) as doc:
            doi = next(link["uri"] for page in list(doc)[:2] for link in page.get_links()
                       if link.get("uri", "").startswith("https://doi.org/"))
            for _, heading, page_no in doc.get_toc():
                hit = NUMBERED.fullmatch(heading)
                if not hit:
                    continue
                number, name = hit.groups()
                useful = any(number == prefix or number.startswith(prefix + ".") for prefix in prefixes)
                useful |= any(prefix.startswith(number + ".") for prefix in prefixes)
                if not useful or EXCLUDE.match(name) or (title.endswith("Myocarditis") and number.startswith("4.9")):
                    continue
                key = title + "/" + number
                location = next((found for index in range(max(0, page_no - 1), min(len(doc), page_no + 1))
                                 if (found := anchor(doc[index], number, name))), None)
                if not location:
                    print(f"Held unverified heading: {key} {name}")
                    continue
                anchors[key] = location
                rows.append([topic, title, number, heading, f"PDF p. {location['page']}", doi])
            if not anchors:
                raise ValueError(f"No verified clinical headings: {title}")
            visuals[title] = index_document(doc, anchors)
            locations.update(anchors)
    (ROOT / "Shared/consensus.tsv").write_text("".join("\t".join(row) + "\n" for row in rows))
    for path, data in (
        ("App/consensus-sections.json", locations), ("Shared/consensus-visuals.json", visuals),
        ("Tools/consensus-pdf-hashes.json", hashes),
    ):
        (ROOT / path).write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n")
    print(f"{len(locations)} verified headings and {sum(len(x['visuals']) for x in visuals.values())} figures and tables.")


if __name__ == "__main__":
    main()
