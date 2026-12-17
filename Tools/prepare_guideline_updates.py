"""Build verified reading anchors for the newer editions in the owner's library."""
import bisect
import hashlib
import json
from pathlib import Path
import re
import shutil

import pymupdf
from index_guideline_visuals import clean

ROOT = Path(__file__).resolve().parents[1]
LIBRARY = Path.home() / "Documents/ChatGPT/ABIM/Cardio-Anki/library/ESC"
# These are study-priority choices across societies, not claims of formal supersession.
DOCUMENTS = [
    ("2026/esc-2026-heart-failure.pdf", "2026 ESC Heart Failure", "2022 Heart Failure", 3, 12),
    ("2025/esc-2025-valvular-heart-disease.pdf", "2025 ESC-EACTS Valvular Heart Disease", "2020 Valvular Heart Disease", 3, 15),
    ("2024/esc-2024-atrial-fibrillation.pdf", "2024 ESC Atrial Fibrillation", "2023 Atrial Fibrillation", 3, 10),
    ("2024/esc-2024-chronic-coronary-syndromes.pdf", "2024 ESC Chronic Coronary Syndromes", "2023 Chronic Coronary Disease", 3, 6),
    ("2024/esc-2024-peripheral-arterial-aortic-diseases.pdf", "2024 ESC Peripheral Arterial and Aortic Diseases", "2022 Aortic Disease", 4, 11),
    ("2022/esc-2022-ventricular-arrhythmias-scd.pdf", "2022 ESC Ventricular Arrhythmias and Sudden Cardiac Death", "2017 Ventricular Arrhythmias and the Prevention of Sudden Cardiac Death", 3, 8),
    ("2021/esc-2021-pacing-crt.pdf", "2021 ESC Cardiac Pacing and CRT", "2018 Bradycardia and Cardiac Conduction Delay", 3, 12),
    ("2019/esc-2019-svt.pdf", "2019 ESC Supraventricular Tachycardia", "2015 Supraventricular Tachycardia", 3, 17),
    ("2018/esc-2018-syncope.pdf", "2018 ESC Syncope", "2017 Syncope", 3, 9),
    ("2021/esc-2021-prevention.pdf", "2021 ESC Cardiovascular Prevention", "2019 Primary Prevention", 3, 6),
]
DOCUMENTS.append(("2025/esc-2025-myocarditis-pericarditis.pdf",
                  "2025 ESC Myocarditis and Pericarditis", "2024 Diagnosis and Management of Myocarditis", 3, 14))
HEADING = re.compile(r"^(\d+(?:\.\d+)?)\.?\s+([A-Z\[].*)$")
CAPTION = re.compile(r"^(Recommendation Table|Figure|Table)\s+(\d+)\s*[.:]?\s+(.+)", re.I)

def location(page, line):
    x0, y0, x1, y1 = line["bbox"]
    return dict(page=page.number + 1, heading=[round(v, 6) for v in
        (x0 / page.rect.width, y0 / page.rect.height, x1 / page.rect.width, y1 / page.rect.height)])

def position(loc):
    return loc["page"], loc["heading"][0] >= 0.49, loc["heading"][1]

def main():
    baseline = [r.split("\t") for r in (ROOT / "Shared/guidelines.tsv").read_text().splitlines()]
    baseline += [r.split("\t") for r in (ROOT / "Shared/consensus.tsv").read_text().splitlines()]
    topics = {r[1]: r[0] for r in baseline}
    rows, anchors, visual_index, registry = [], {}, {}, []
    for filename, title, previous, first, last in DOCUMENTS:
        path = LIBRARY / filename
        doc = pymupdf.open(path)
        links = [l.get("uri", "") for p in list(doc)[:2] for l in p.get_links()]
        doi = next((u for u in links if "doi.org/10." in u), None)
        if not doi:
            text = " ".join(p.get_text() for p in list(doc)[:2])
            match = re.search(r"10\.1093/(?:eurheartj|EURHEARTJ)/[a-zA-Z0-9]+", text)
            if not match:
                raise ValueError("Missing DOI " + title)
            doi = "https://doi.org/" + match[0]
        doi = doi.replace("http://", "https://")
        sections, visuals = {}, {}
        for page in doc:
            for block in page.get_text("dict", flags=pymupdf.TEXTFLAGS_DICT & ~pymupdf.TEXT_PRESERVE_IMAGES)["blocks"]:
                lines = block["lines"]
                for i, line in enumerate(lines):
                    text = clean("".join(s["text"] for s in line["spans"]))
                    hit = HEADING.fullmatch(text)
                    size = line["spans"][0]["size"]
                    if hit and size >= 12 and (first <= int(hit[1].split(".")[0]) <= last
                            or (hit[1] == "2.1" and "what is new" in hit[2].lower())):
                        # Complete wrapped headings from the same display-font block.
                        parts = [hit[2]]
                        for following in lines[i + 1:]:
                            if abs(following["spans"][0]["size"] - size) > 0.2:
                                break
                            parts.append(clean("".join(s["text"] for s in following["spans"])))
                        key = title + "/" + hit[1]
                        if key in sections:
                            raise ValueError("Duplicate heading " + key)
                        sections[key] = location(page, line)
                        rows.append([topics[previous], title, hit[1], hit[1] + ". " + " ".join(parts),
                                     f"PDF p. {page.number + 1}", doi])
                    cap = CAPTION.match(text)
                    if cap and "continued" not in cap[3].lower() and page.number > 4 and i == 0 and not re.search(r"\.{3}|…", text):
                        label = cap[1].title() + " " + cap[2]
                        key = label + f"/p{page.number + 1}"
                        # Keep the source caption's opening line; the whole caption is in the PDF.
                        visuals[key] = dict(id=key, label=label, title=cap[3], location=location(page, line))
        if len(sections) < 5:
            raise ValueError("Insufficient verified headings " + title)
        starts = sorted((position(loc), key) for key, loc in sections.items())
        assignments = {}
        for key, visual in visuals.items():
            index = bisect.bisect_right([x[0] for x in starts], position(visual["location"])) - 1
            if index >= 0:
                assignments.setdefault(starts[index][1], []).append(key)
        anchors.update(sections)
        visual_index[title] = dict(visuals=visuals, sections=assignments)
        registry.append(dict(previous=previous, current=title, source=doi, verified="2026-12-02",
                             filename=filename, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                             relationship="Newer ESC guidance; ACC/AHA guidance retained for comparison"))
        shutil.copyfile(path, ROOT / "App/GuidelinePDFs" / (title + ".pdf"))
        print(title, len(sections), "headings", len(visuals), "visuals")
    for previous, current in [
        ("2024 Patients Hospitalized With Heart Failure (Focused Update)", "2026 ESC Heart Failure"),
        ("2024 Treatment of Heart Failure With Reduced Ejection Fraction", "2026 ESC Heart Failure"),
    ]:
        edition = next(item for item in registry if item["current"] == current)
        registry.append(dict(edition, previous=previous))
    (ROOT / "Shared/updates.tsv").write_text("".join("\t".join(r) + "\n" for r in rows))
    for name, data in [("App/update-sections.json", anchors), ("Shared/update-visuals.json", visual_index),
                       ("Shared/guideline-updates.json", registry)]:
        (ROOT / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")

if __name__ == "__main__":
    main()
