"""Check every assigned section against the text at its anchor in the staged PDF editions."""
import csv
import json
import math
import unicodedata
from collections import defaultdict
from pathlib import Path

import pymupdf

ROOT = Path(__file__).resolve().parents[1]


def normalized(text):
    text = unicodedata.normalize("NFKD", text).casefold().replace("ı", "i")
    return "".join(c for c in text if c.isalnum())


def main():
    index = json.loads((ROOT / "App/guideline-sections.json").read_text())
    titles = json.loads((ROOT / "Tools/guideline-pdf-hashes.json").read_text())
    grouped = defaultdict(list)
    expected = set()
    with (ROOT / "Shared/guidelines.tsv").open() as source:
        for row in csv.reader(source, delimiter="\t"):
            if row[2] == "trial":
                continue
            key = f"{row[1]}/{row[2]}"
            expected.add(key)
            grouped[row[1]].append((key, row[3], row[4]))
    assert expected == set(index) and set(grouped) == set(titles)
    for title, readings in grouped.items():
        with pymupdf.open(ROOT / "App/GuidelinePDFs" / (title + ".pdf")) as document:
            page_lines = {}
            for key, section, page_label in readings:
                page_number = index[key]["page"]
                assert page_label == f"PDF p. {page_number}" and 1 <= page_number <= len(document), key
                page = document[page_number - 1]
                x, y, right, bottom = index[key]["heading"]
                assert 0 <= x < right <= 1 and 0 <= y < bottom <= 1 and page.rotation == 0, key
                if page_number not in page_lines:
                    blocks = page.get_text("dict", flags=pymupdf.TEXTFLAGS_TEXT)["blocks"]
                    page_lines[page_number] = [
                        (line["bbox"], "".join(span["text"] for span in line["spans"]))
                        for block in blocks for line in block.get("lines", [])
                    ]
                lines = page_lines[page_number]
                heading = normalized(section)
                matched = any(
                    math.isclose(box[0], x * page.rect.width, abs_tol=0.025)
                    and math.isclose(box[1], y * page.rect.height, abs_tol=0.025)
                    and normalized("".join(text for _, text in lines[i:i + 9])).startswith(heading)
                    for i, (box, _) in enumerate(lines)
                )
                assert matched, f"Heading at PDF page {page_number} does not match {key}"
    print(f"PASS: {len(index)} section headings on the assigned pages of {len(grouped)} local PDFs")


if __name__ == "__main__":
    main()
