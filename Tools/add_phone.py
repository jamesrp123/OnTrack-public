"""Add a phone to automatic On Track delivery, e.g. Partner's. The installer keeps a copy next to the
worker, so it runs from any checkout or branch:
    python3 ~/Library/Application\\ Support/OnTrack/AutoDeliver/add_phone.py partner

Plug the phone into this Mac with a cable, unlock it and tap Trust. The script finds the
connected iPhone that auto-delivery does not know yet (or takes `--udid`), saves it under the
given name in AutoDeliver/config.json and starts a delivery tick. It never reinstalls the
worker, so it cannot roll the agent back to an older checkout's copy. From then on every new main commit installs whenever the phone is plugged in or
on the same network and unlocked. The first install registers the phone with the team and
copies the offline Family timeline. Signing, team, bundle IDs and entitlements are unchanged.

First time on a phone (cannot be done from the Mac): Settings > Privacy & Security >
Developer Mode > On, restart, then confirm Turn On. The switch appears only after the phone
has been connected to this Mac with Xcode installed. On first launch, pick the profile.
"""
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path.home() / "Library/Application Support/OnTrack/AutoDeliver"
def _personal():
    """Private values (email account, device UDIDs) from Personal.config, kept out of the public repo.
    Looked up in $ONTRACK_PERSONAL, then ~/Library/Application Support/OnTrack/Personal.config."""
    import json as _json
    import os as _os
    from pathlib import Path as _Path
    path = _Path(_os.environ.get("ONTRACK_PERSONAL") or
                 _Path.home() / "Library/Application Support/OnTrack/Personal.config")
    try:
        return _json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


PERSONAL = _personal()

JAMES = set(PERSONAL.get("devices", {}).values())
LABEL = "com.jamesplumb.ontrack-auto-deliver"


def connected_phones():
    """(udid, name, state line) for each iPhone devicectl lists."""
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "devices.json"
        subprocess.run(["xcrun", "devicectl", "list", "devices", "--json-output", str(path)],
                       capture_output=True, text=True)
        try:
            devices = json.loads(path.read_text())["result"]["devices"]
        except (OSError, ValueError, KeyError):
            return []
    phones = []
    for d in devices:
        hw, props, conn = d.get("hardwareProperties", {}), d.get("deviceProperties", {}), d.get("connectionProperties", {})
        if hw.get("platform") != "iOS" or hw.get("deviceType") != "iPhone" or hw.get("reality") != "physical":
            continue
        udid = hw.get("udid")
        if udid:
            phones.append((udid, props.get("name", "iPhone"), conn.get("pairingState", "?"),
                           props.get("developerModeStatus", "?"), conn.get("tunnelState", "?")))
    return phones


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("name", help="short name for the phone, e.g. partner")
    parser.add_argument("--udid", help="the phone's UDID, if more than one new phone is connected")
    parser.add_argument("--quiet", action="store_true", help="install without opening the app")
    args = parser.parse_args()
    name = args.name.lower()
    if name in ("iphone", "ipad"):
        sys.exit("iphone and ipad are James's devices; pick another name")

    config_path = ROOT / "config.json"
    try:
        config = json.loads(config_path.read_text())
    except (OSError, ValueError):
        config = {}
    devices = config.setdefault("devices", {})
    known = JAMES | set(devices.values())

    udid = args.udid or devices.get(name)
    phones = connected_phones()
    if not udid:
        new = [p for p in phones if p[0] not in known]
        if len(new) != 1:
            listed = "\n".join(f"  {p[0]}  {p[1]}  paired={p[2]} developerMode={p[3]}" for p in phones) or "  none"
            sys.exit(f"Found {len(new)} new iPhones. Plug in one phone, unlock it, tap Trust, "
                     f"or pass --udid.\niPhones seen:\n{listed}")
        udid = new[0][0]
    seen = [p for p in phones if p[0] == udid]
    if seen and seen[0][2] != "paired":
        # Shows the Trust prompt on the phone; tap Trust and enter the passcode.
        subprocess.run(["xcrun", "devicectl", "manage", "pair", "--device", udid])
    for p in phones:
        if p[0] == udid:
            print(f"{name}: {p[1]} {udid}, paired={p[2]}, developerMode={p[3]}, connection={p[4]}")
            if p[3] not in ("enabled", "?"):
                print("Developer Mode is off: on the phone open Settings > Privacy & Security > "
                      "Developer Mode, turn it on and restart. Delivery retries every 5 minutes.")
    devices[name] = udid
    quiet = set(config.get("quiet", []))
    (quiet.add if args.quiet else quiet.discard)(name)
    config["quiet"] = sorted(quiet)
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    config_path.write_text(json.dumps(config, indent=2))

    domain = f"gui/{subprocess.check_output(['id', '-u'], text=True).strip()}/{LABEL}"
    if subprocess.run(["launchctl", "kickstart", domain]).returncode:
        sys.exit("The auto-deliver agent is not loaded: run python3 Tools/install_auto_deliver.py from a main checkout.")
    print(f"{name} added. Watch progress: tail -f '{ROOT / 'deliver.log'}'")


if __name__ == "__main__":
    main()
