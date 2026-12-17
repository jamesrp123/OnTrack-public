"""Prepare a private offline page from Claude's HTML export and verified record data."""
import argparse
import json
import os
from pathlib import Path
import re
import tempfile


def prepare(source, seed):
    if not isinstance(seed, dict) or not seed.get("shared/settings", {}).get("lmp"):
        raise ValueError("The saved timeline needs verified dating settings.")
    start = "/* ---------- boot ---------- */"
    end = "\n})();\n</script>"
    if source.count(start) != 1 or source.count(end) != 1 or 'id="wheelPanel"' not in source:
        raise ValueError("Unrecognized timeline export.")
    before, after = source.split(start)
    _, closing = after.split(end)
    adapter = Path(__file__).with_name("family_timeline_offline.js").read_text()
    page = before + adapter + end + closing
    page = re.sub(r'<link\b[^>]*href="https://fonts\.(?:googleapis|gstatic)\.com[^"]*"[^>]*>', '', page)
    policy = ("default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
              "img-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'; frame-src 'none'")
    page = page.replace("<head>", '<head><meta http-equiv="Content-Security-Policy" content="' + policy + '">', 1)
    data = json.dumps(seed, ensure_ascii=True, allow_nan=False).replace("<", r"\u003c")
    page = page.replace("</head>", '<script type="application/json" id="ontrack-seed">' + data + '</script></head>', 1)
    page = page.replace("</head>", "<style>#reqBtn,#reqHint,#askbox,#dAskBox{display:none!important}</style></head>", 1)
    for old, new in {
        ">Change this page<": ">Timeline history<",
        "Use these dates for both of us": "Use these dates on this iPhone",
        "the whole page updates for both of you": "the whole timeline updates",
        "Changes here show up for both of you.": "Changes are saved on this iPhone.",
        "Changes here apply for both of you right away.": "Changes are saved on this iPhone.",
        "Checkmarks are shared between the two of you.": "Checkmarks are saved on this iPhone.",
        "Every question asked in the Claude box above is saved here with its answer, along with answers from James's Claude thread. Both of you see the same list.": "Questions and answers saved from the original timeline.",
        "Nothing yet. Press Add, or tell Claude what to add, like your first OB appointment.": "Nothing yet. Tap Add to save a note or appointment.",
        "Check your connection and try again.": "Try again.",
    }.items():
        page = page.replace(old, new)
    return page


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("export", "records", "output"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    page = prepare(args.export.read_text(), json.loads(args.records.read_text()))
    args.output.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=args.output.parent, delete=False) as tmp:
        tmp.write(page)
    os.replace(tmp.name, args.output)
