"""Install the On Track auto-delivery LaunchAgent (iPhone, iPad and Mac installs)."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

label = "com.jamesplumb.ontrack-auto-deliver"
root = Path.home() / "Library/Application Support/OnTrack/AutoDeliver"
root.mkdir(mode=0o700, parents=True, exist_ok=True)
source = Path(__file__).with_name("auto_deliver.py")
worker = root / source.name
staged = worker.with_suffix(".new")
shutil.copyfile(source, staged)
staged.chmod(0o600)
staged.replace(worker)
# A copy of add_phone.py beside the worker, so adding a phone works whatever branch the checkout is on.
shutil.copyfile(source.with_name("add_phone.py"), root / "add_phone.py")
# Keep phones and other settings already in config.json; only the repo path is refreshed.
config_path = root / "config.json"
try:
    config = json.loads(config_path.read_text())
except (OSError, ValueError):
    config = {}
config["repo"] = str(source.resolve().parents[1])
config_path.write_text(json.dumps(config, indent=2))

agent = Path.home() / "Library/LaunchAgents" / (label + ".plist")
agent.parent.mkdir(parents=True, exist_ok=True)
with agent.open("wb") as handle:
    plistlib.dump(dict(Label=label, ProgramArguments=[sys.executable, str(worker)],
                       RunAtLoad=True, StartInterval=300, ProcessType="Background",
                       StandardErrorPath=str(root / "agent.log")), handle)
domain = f"gui/{os.getuid()}"
if subprocess.run(["launchctl", "print", domain + "/" + label], capture_output=True).returncode == 0:
    subprocess.run(["launchctl", "bootout", domain + "/" + label], check=True)
subprocess.run(["launchctl", "bootstrap", domain, str(agent)], check=True)
print("installed", label)
