"""Relay On Track's James-only check-offs between the owner's paired devices."""
import argparse
import base64
import datetime
import concurrent.futures
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import uuid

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

DEVICES = {name: udid for name, udid in PERSONAL.get("devices", {}).items() if name in ("iphone", "ipad")}
APP = "com.jamesplumb.ontrack"
ROOT = Path.home() / "Library/Application Support/OnTrack/CheckoffSync"
EXPORT = "ontrack-checkoffs-v1.json"
INBOX = "ontrack-checkoffs-inbox-v1.json"
MAX_BYTES = 5_000_000
MAC_WIDGET_DIR = Path.home() / "Library/Group Containers/33U62D4LL2.ontrack.mac"


def transfer(device, direction, name, local):
    remote = "Documents/" + name
    source, destination = (remote, str(local)) if direction == "from" else (str(local), remote)
    subprocess.run(
        ["/usr/bin/xcrun", "devicectl", "device", "copy", direction, "--device", device,
         "--domain-type", "appDataContainer", "--domain-identifier", APP,
         "--source", source, "--destination", destination, "--timeout", "14", "--quiet"],
        check=True, capture_output=True, timeout=19,
    )


def read_packet(path):
    if not path.is_file() or path.stat().st_size > MAX_BYTES:
        return None
    data = path.read_bytes()
    try:
        value = json.loads(data)
        if value["version"] != 1 or not isinstance(value["records"], dict) or len(value["records"]) > 20_000:
            return None
        uuid.UUID(value["deviceID"])
        return value, hashlib.sha256(data).hexdigest()
    except (TypeError, ValueError, KeyError):
        return None


def pull(key, device, scratch):
    pending = scratch / f"{key}.json"
    try:
        transfer(device, "from", EXPORT, pending)
    except (OSError, subprocess.SubprocessError):
        return None
    packet = read_packet(pending)
    if packet:
        pending.replace(ROOT / f"{key}.json")
    return packet


def publish_mac_widget(packets):
    if not MAC_WIDGET_DIR.is_dir():
        return
    today = datetime.date.today().isoformat()
    snapshots = [packet.get("today") for packet in packets]
    dashboard = next((item for item in snapshots if isinstance(item, dict) and item.get("date") == today), None)
    if not dashboard or not isinstance(dashboard.get("items"), list):
        return
    items = []
    for item in dashboard["items"][:7]:
        if not isinstance(item, dict):
            continue
        item_id, title = item.get("id"), item.get("title")
        if not isinstance(item_id, str) or not isinstance(title, str):
            continue
        key = today + "|" + item_id
        candidates = [packet["records"][key] for packet in packets if key in packet["records"]]
        done = item.get("done") is True
        if candidates:
            try:
                winner = max(candidates, key=lambda entry: (entry["timestamp"], entry["origin"]))
                done = json.loads(base64.b64decode(winner["payload"], validate=True)).get("complete") is True
            except (TypeError, ValueError, KeyError, AttributeError):
                continue
        items.append(dict(id=item_id, title=title, done=done))
    output = MAC_WIDGET_DIR / "checklist.json"
    data = json.dumps(dict(date=today, items=items), sort_keys=True)
    try:
        if output.is_file() and output.read_text() == data:
            return
        with tempfile.NamedTemporaryFile(mode="w", dir=MAC_WIDGET_DIR, delete=False) as pending:
            pending.write(data)
        Path(pending.name).replace(output)
    except OSError:
        pass


def relay_email(scratch):
    email_root = Path.home() / "Library/Application Support/OnTrack/Email"
    snapshot = email_root / "ontrack-email-v1.json"
    if not snapshot.is_file():
        return
    results = {}
    incoming = email_root / "incoming"
    incoming.mkdir(mode=0o700, parents=True, exist_ok=True)
    for key, device in DEVICES.items():
        results[key] = dict(ownerVerified=False, feedbackRead=False, snapshotDelivered=False)
        owner = scratch / (key + "-email-owner.json")
        try:
            transfer(device, "from", "ontrack-email-owner-v1.json", owner)
            marker = json.loads(owner.read_text())
            if marker != {"owner": "james", "version": "1"}:
                continue
            results[key]["ownerVerified"] = True
            feedback = scratch / (key + "-email-feedback.json")
            try:
                transfer(device, "from", "ontrack-email-feedback-v1.json", feedback)
                if feedback.stat().st_size <= MAX_BYTES:
                    value = json.loads(feedback.read_text())
                    if value.get("account") == PERSONAL.get("emailAccount", "you@example.edu") and value.get("version") == 1:
                        feedback.replace(incoming / (key + ".json"))
                        results[key]["feedbackRead"] = True
            except (OSError, ValueError, subprocess.SubprocessError):
                pass
            # Merge feedback before publishing the packet back to either device.
            worker = Path(__file__).with_name("email_bridge.py")
            subprocess.run([__import__("sys").executable, str(worker), "sync"], check=True, capture_output=True, timeout=10)
            transfer(device, "to", "ontrack-email-v1.json", snapshot)
            results[key]["snapshotDelivered"] = True
        except (OSError, ValueError, subprocess.SubprocessError):
            continue

    report = email_root / "transport.json"
    with tempfile.NamedTemporaryFile(mode="w", dir=email_root, delete=False) as pending:
        json.dump({"at": datetime.datetime.now(datetime.timezone.utc).isoformat(), "devices": results}, pending)
    Path(pending.name).chmod(0o600)
    Path(pending.name).replace(report)


def run():
    with tempfile.TemporaryDirectory(dir=ROOT) as directory:
        scratch = Path(directory)
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            futures = {key: pool.submit(pull, key, device, scratch) for key, device in DEVICES.items()}
            live = {key: future.result() for key, future in futures.items()}
        # James-only email summaries and feedback use this existing transport; no new scheduler.
        relay_email(scratch)
        receipt = ROOT / "receipt.json"
        try:
            sent = json.loads(receipt.read_text())
        except (OSError, ValueError):
            sent = {}
        for key, device in DEVICES.items():
            other = "ipad" if key == "iphone" else "iphone"
            cached = ROOT / f"{other}.json"
            peer = read_packet(cached)
            if not live[key] or not peer or live[key][0]["deviceID"] == peer[0]["deviceID"]:
                continue
            marker = [live[key][0]["deviceID"], peer[1]]
            if sent.get(key) == marker:
                continue
            try:
                transfer(device, "to", INBOX, cached)
            except (OSError, subprocess.SubprocessError):
                continue
            sent[key] = marker
        pending_receipt = scratch / "receipt.json"
        pending_receipt.write_text(json.dumps(sent, sort_keys=True))
        pending_receipt.replace(receipt)
        available = [read_packet(ROOT / f"{key}.json") for key in DEVICES]
        publish_mac_widget([packet[0] for packet in available if packet])
        return live, sent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--once", action="store_true", help="Print a finite transport status for one pass.")
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / "relay.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        live, sent = run()
        if args.once:
            print(json.dumps({key: {"exportRead": bool(live[key]), "inboxDelivered": key in sent}
                              for key in DEVICES}, sort_keys=True))


if __name__ == "__main__":
    main()
