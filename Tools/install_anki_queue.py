"""Install the On Track reading-queue helper in the current user's macOS session."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

label = "com.jamesplumb.ontrack-anki-queue"
root = Path.home() / "Library/Application Support/OnTrack/AnkiQueue"
root.mkdir(parents=True, exist_ok=True, mode=0o700)
worker = root / "anki_queue.py"
shutil.copyfile(Path(__file__).with_name(worker.name), worker.with_suffix(".new"))
worker.with_suffix(".new").replace(worker)
agent = Path.home() / "Library/LaunchAgents" / (label + ".plist")
agent.parent.mkdir(parents=True, exist_ok=True)
domain = f"gui/{os.getuid()}"
with agent.open("wb") as output:
    plistlib.dump(dict(Label=label, ProgramArguments=[sys.executable, str(worker), "--scheduled"],
                       RunAtLoad=True, StartInterval=120, ProcessType="Background",
                       StandardErrorPath=str(root / "worker.log")), output)
if subprocess.run(["launchctl", "print", domain + "/" + label], capture_output=True).returncode == 0:
    subprocess.run(["launchctl", "bootout", domain + "/" + label], check=True)
subprocess.run(["launchctl", "bootstrap", domain, str(agent)], check=True)
