"""Install the On Track check-off relay as a local macOS LaunchAgent."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

label = "com.jamesplumb.ontrack-checkoff-sync"
root = Path.home() / "Library/Application Support/OnTrack/CheckoffSync"
root.mkdir(mode=0o700, parents=True, exist_ok=True)
source = Path(__file__).with_name("checkoff_relay.py")
worker = root / source.name
staged = worker.with_suffix(".new")
shutil.copyfile(source, staged)
staged.chmod(0o600)
staged.replace(worker)
email_source = source.with_name("email_bridge.py")
email_staged = root / "email_bridge.new"
shutil.copyfile(email_source, email_staged)
email_staged.chmod(0o600)
email_staged.replace(root / "email_bridge.py")

agent = Path.home() / "Library/LaunchAgents" / (label + ".plist")
agent.parent.mkdir(parents=True, exist_ok=True)
with agent.open("wb") as handle:
    plistlib.dump(dict(Label=label, ProgramArguments=[sys.executable, str(worker)],
                       RunAtLoad=True, StartInterval=45, ProcessType="Background",
                       StandardErrorPath=str(root / "relay.log")), handle)
domain = f"gui/{os.getuid()}"
if subprocess.run(["launchctl", "print", domain + "/" + label], capture_output=True).returncode == 0:
    subprocess.run(["launchctl", "bootout", domain + "/" + label], check=True)
subprocess.run(["launchctl", "bootstrap", domain, str(agent)], check=True)
