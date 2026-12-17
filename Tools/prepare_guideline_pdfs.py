"""Stage James's local guideline editions for the app-only Xcode resource group."""
import argparse
import hashlib
import json
import shutil
import tempfile
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, default=Path.home() / "Documents/ACC/Guidelines")
    parser.add_argument("--consensus-library", type=Path, default=Path.home() / "Documents/ACC/Expert Consensus")
    parser.add_argument("--cardio-library", type=Path,
                        default=Path.home() / "Documents/ChatGPT/ABIM/Cardio-Anki/library")
    args = parser.parse_args()
    catalog = json.loads((PROJECT / "Tools/guideline-pdf-hashes.json").read_text())
    consensus = json.loads((PROJECT / "Tools/consensus-pdf-hashes.json").read_text())
    udmi = json.loads((PROJECT / "Tools/udmi-pdf.json").read_text())
    updates = json.loads((PROJECT / "Shared/guideline-updates.json").read_text())
    updated = {item["current"]: item for item in updates}
    editions = catalog | consensus | {udmi["title"]: udmi["sha256"]} | {
        title: item["sha256"] for title, item in updated.items()
    }
    destination = PROJECT / "App/GuidelinePDFs"
    destination.mkdir(exist_ok=True)
    for title, expected in editions.items():
        filename = title + ".pdf"
        target = destination / filename
        if target.is_file() and digest(target) == expected:
            continue
        if title in updated:
            source = args.cardio_library / "ESC" / updated[title]["filename"]
        elif title == udmi["title"]:
            source = args.cardio_library / udmi["filename"]
        elif title in consensus:
            matches = list(args.consensus_library.rglob(filename))
            if len(matches) != 1:
                raise SystemExit(f"Expected one local consensus edition: {filename}.")
            source = matches[0]
        else:
            source = args.library / title[:4] / title / filename
        if not source.is_file() or digest(source) != expected:
            raise SystemExit(f"Missing or changed edition: {source}. Verify its section pages before staging.")
        with tempfile.TemporaryDirectory(dir=destination) as tmp:
            staged = Path(tmp) / filename
            shutil.copyfile(source, staged)
            if digest(staged) != expected:
                raise SystemExit(f"Incomplete copy of {filename}")
            staged.replace(target)
    print(f"Verified {len(editions)} local guideline and consensus PDFs in the app resources.")


if __name__ == "__main__":
    main()
