"""Install the newest main build on James's iPhone, iPad and Mac, and any extra phones.

Runs from the com.jamesplumb.ontrack-auto-deliver LaunchAgent. Each tick fetches
origin/main (config.json "branch" overrides it) into a private worktree, builds when the
commit changed, and installs on every target that does not have that commit yet. A locked or
unreachable device stays pending and is retried on the next tick. Extra phones
(such as Partner's, added with Tools/add_phone.py) come from config.json "devices", and
those listed in "quiet" get the install without the app being opened. A phone that has never
had an install is registered with the team first (a build with that phone as the destination),
then receives the Family timeline copy after its first install. James's twins section is relayed
from his iPhone to the other phones each tick (relay_family). Signing, team, bundle IDs and
entitlements come from the project unchanged.
"""
import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

BRANCH = "main"
ROOT = Path.home() / "Library/Application Support/OnTrack/AutoDeliver"
CONFIG = ROOT / "config.json"
STATE = ROOT / "state.json"
SRC = ROOT / "src"
DERIVED = ROOT / "build"
LOG = ROOT / "deliver.log"
IOS_BUNDLE = "com.jamesplumb.ontrack"
MAC_APP = Path("/Applications/On Track for Mac.app")
# Scan reads written on this Mac (date -> text). They never go into the repo: each tick copies
# a changed file into the app's own Documents folder on every reachable device.
READS = Path.home() / "Library/Application Support/OnTrack/ButterflyExport/reads.json"
# Saved scans (YYYY-MM-DD_HHMM_<study>_<nn>.png/mp4) are copied straight into the app's
# Documents/DeliveredScans on each device, so a study shows up without waiting for iCloud Photos.
# Days before SCANS_FROM already reached James's iPhone through the Photos album. The iPad never
# imported that album (it showed only week 6 on December 11), so it gets the whole backlog too.
SCANS = READS.parent / "scans"
SCANS_FROM = "2026-12-08"  # James's iPhone; every other device gets the whole backlog.
SCAN_BUDGET_SECONDS = 600
# A commit whose tests or build failed is not retried every tick. It is retried
# after this many seconds (covers signing or Xcode hiccups) or on a new commit.
RETRY_FAILED_SECONDS = 6 * 3600
TEST_SCRIPTS = ["Tests/run-fuel-podcasts.sh", "Tests/run-podcast-transcripts.sh", "Tests/run-home.sh"]
# Offline Family timeline: copied into a phone's app data on its first install (see AGENTS.md).
TIMELINE = Path.home() / "Library/Application Support/OnTrack/FamilyTimeline"
# James's own devices; config.json "devices" adds more, e.g. {"partner": "<UDID>"}.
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


QUIET = set()
# Devices in config.json "hold" get files and scans but no app installs, e.g. while James's iPhone
# runs an unmerged branch build that main must not replace.
HOLD = set()


def log(message):
    stamp = time.strftime("%Y-%m-%d %H:%M:%S")
    with LOG.open("a") as handle:
        handle.write(f"{stamp} {message}\n")


def run(args, cwd=None, timeout=1800):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    return result.returncode, (result.stdout + result.stderr)[-4000:]


def notify(text):
    subprocess.run(["osascript", "-e", f'display notification "{text}" with title "On Track"'],
                   capture_output=True)


def load(path, default):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default


def save_state(state):
    tmp = STATE.with_suffix(".new")
    tmp.write_text(json.dumps(state, indent=2))
    tmp.replace(STATE)


def recently_failed(state, key, head):
    """True while a failure at this commit is still inside its retry window."""
    if state.get(f"failed_{key}") != head:
        return False
    return time.time() - state.get(f"failed_{key}_at", 0) < RETRY_FAILED_SECONDS


def record_failure(state, key, head, label, out):
    log(f"{label} failed at {head[:7]}: " + out[-800:])
    if state.get(f"failed_{key}") != head:
        notify(f"{label} failed at {head[:7]}; see deliver.log")
    state[f"failed_{key}"] = head
    state[f"failed_{key}_at"] = time.time()


def clear_failure(state, key):
    state.pop(f"failed_{key}", None)
    state.pop(f"failed_{key}_at", None)


def run_tests(state, head):
    """Run the logic tests once per commit; nothing installs if they fail."""
    if state.get("tested") == head:
        return True
    if recently_failed(state, "tests", head):
        return False
    for script in TEST_SCRIPTS:
        if not (SRC / script).exists():
            continue
        code, out = run(["bash", script], cwd=SRC, timeout=1800)
        if code:
            record_failure(state, "tests", head, f"Tests ({Path(script).name})", out)
            return False
    clear_failure(state, "tests")
    state["tested"] = head
    log(f"tests passed at {head[:7]}")
    return True


def sync_source(repo):
    code, out = run(["git", "-C", repo, "fetch", "origin", BRANCH], timeout=300)
    if code:
        log("fetch failed: " + out.strip().splitlines()[-1] if out.strip() else "fetch failed")
        return None
    head = run(["git", "-C", repo, "rev-parse", "FETCH_HEAD"])[1].strip()
    if not SRC.exists():
        run(["git", "-C", repo, "worktree", "prune"])
        code, out = run(["git", "-C", repo, "worktree", "add", "--detach", str(SRC), head])
        if code:
            log("worktree add failed: " + out.strip())
            return None
    else:
        code, out = run(["git", "-C", str(SRC), "checkout", "--detach", "--force", head])
        if code:
            log("checkout failed: " + out.strip())
            return None
    # Keep the main checkout current only when it is clean and on the branch.
    branch = run(["git", "-C", repo, "branch", "--show-current"])[1].strip()
    dirty = run(["git", "-C", repo, "status", "--porcelain"])[1].strip()
    if branch == BRANCH and not dirty:
        run(["git", "-C", repo, "merge", "--ff-only", "FETCH_HEAD"])
    return head


def build_ios(state, head, register=None):
    """Build once per commit. `register` names a connected phone the signing profile may not
    include yet: building with it as the destination lets Xcode add it to the team and profile."""
    if state.get("built_ios") == head and not register:
        return True
    if recently_failed(state, "ios", head):
        return False
    run([sys.executable, "Tools/prepare_guideline_pdfs.py"], cwd=SRC)
    destination = f"id={DEVICES[register]}" if register else "generic/platform=iOS"
    code, out = run(["xcodebuild", "-project", "OnTrack.xcodeproj", "-scheme", "OnTrack",
                     "-configuration", "Debug", "-destination", destination,
                     "-derivedDataPath", str(DERIVED / "ios"), "-allowProvisioningUpdates",
                     *(["-allowProvisioningDeviceRegistration"] if register else []),
                     "build"], cwd=SRC, timeout=3600)
    if code:
        if register:
            # Usually Developer Mode is off or the phone has not trusted this Mac yet.
            log(f"{register}: registration build failed (Developer Mode on? Trust this Mac?): " + out[-600:])
            if state.get(f"register_failed_{register}") != head:
                notify(f"{register}: needs Trust and Developer Mode; see deliver.log")
            state[f"register_failed_{register}"] = head
            state[f"register_failed_{register}_at"] = time.time()
            return False
        record_failure(state, "ios", head, "iOS build", out)
        return False
    clear_failure(state, "ios")
    state["built_ios"] = head
    if register:
        state[f"registered_{register}"] = True
        state.pop(f"register_failed_{register}", None)
        state.pop(f"register_failed_{register}_at", None)
        log(f"{register}: registered for signing at {head[:7]}")
    return True


REGISTER_RETRY_SECONDS = 30 * 60


def needs_registration(state, name, head):
    """A never-installed extra phone. After a failed try (Developer Mode off, not trusted) wait
    30 minutes before another full build, unless the commit changed."""
    if name in ("iphone", "ipad") or state.get(f"registered_{name}") or state.get(name):
        return False
    return not (state.get(f"register_failed_{name}") == head
                and time.time() - state.get(f"register_failed_{name}_at", 0) < REGISTER_RETRY_SECONDS)


def push_timeline(state, name):
    """Copy the offline Family timeline once, after a phone's first install; app updates keep it."""
    if state.get(f"timeline_{name}") or not TIMELINE.is_dir():
        return
    files = sorted(p for p in TIMELINE.rglob("*") if p.is_file() and not p.name.startswith("."))
    for path in files:
        target = "Library/Application Support/FamilyTimeline/" + str(path.relative_to(TIMELINE))
        code, out = run(["xcrun", "devicectl", "device", "copy", "to", "--device", DEVICES[name],
                         "--source", str(path), "--destination", target,
                         "--domain-type", "appDataContainer", "--domain-identifier", IOS_BUNDLE], timeout=180)
        if code:
            log(f"{name}: timeline copy pending ({out.strip().splitlines()[-1] if out.strip() else 'failed'})")
            return
    state[f"timeline_{name}"] = True
    log(f"{name}: Family timeline copied ({len(files)} files)")


def device_status():
    code, out = run(["xcrun", "devicectl", "list", "devices"], timeout=120)
    status = {}
    for line in out.splitlines():
        for name, udid in DEVICES.items():
            if udid in line:
                status[name] = "unavailable" if "unavailable" in line else "available"
    return status


def deliver_device(state, head, name):
    udid = DEVICES[name]
    app = DERIVED / "ios/Build/Products/Debug-iphoneos/OnTrack.app"
    code, out = run(["xcrun", "devicectl", "device", "install", "app", "--device", udid, str(app)],
                    timeout=600)
    if code:
        lower = out.lower()
        if "provision" in lower or "profile" in lower:
            # The signing profile does not include this phone yet: register it on the next tick.
            state.pop(f"registered_{name}", None)
            reason = "not in signing profile; registering next"
        else:
            reason = "locked" if "lock" in lower else "not reachable"
        if state.get(f"pending_{name}") != head:
            log(f"{name}: install pending at {head[:7]} ({reason})")
            state[f"pending_{name}"] = head
        return
    state[name] = head
    state.pop(f"pending_{name}", None)
    push_timeline(state, name)
    if name in QUIET:
        log(f"{name}: {head[:7]} installed quietly")
        return
    code, out = run(["xcrun", "devicectl", "device", "process", "launch", "--device", udid,
                     IOS_BUNDLE], timeout=120)
    launched = "launched" if code == 0 else "installed; launch waits for unlock"
    log(f"{name}: {head[:7]} {launched}")
    notify(f"Updated on {name} ({head[:7]})")


# Small JSON files sent to each device's Documents folder: reads, and the chosen key view per day.
DELIVERED_FILES = [("reads", READS, "Documents/ScanReads.json"),
                   ("keys", READS.parent / "keys.json", "Documents/ScanKeys.json")]


def push_reads(state):
    """Copy each changed JSON file to every reachable device; the app takes it in when opened."""
    status = None
    for label, path, destination in DELIVERED_FILES:
        try:
            data = path.read_bytes()
            json.loads(data)
        except (OSError, ValueError):
            continue
        stamp = hashlib.sha256(data).hexdigest()[:16]
        wanting = [n for n in DEVICES if state.get(f"{label}_{n}") != stamp]
        if not wanting:
            continue
        status = status or device_status()
        for name in wanting:
            if status.get(name) != "available":
                continue
            code, out = run(["xcrun", "devicectl", "device", "copy", "to", "--device", DEVICES[name],
                             "--source", str(path), "--destination", destination,
                             "--domain-type", "appDataContainer", "--domain-identifier", IOS_BUNDLE], timeout=180)
            if code == 0:
                state[f"{label}_{name}"] = stamp
                log(f"{name}: scan {label} delivered")
            elif state.get(f"{label}_{name}_failed") != stamp:
                state[f"{label}_{name}_failed"] = stamp
                log(f"{name}: scan {label} pending ({out.strip().splitlines()[-1] if out.strip() else 'copy failed'})")


def push_scans(state):
    """Copy saved scans each reachable device has not received yet; the app imports and removes them."""
    try:
        names = sorted(p.name for p in SCANS.iterdir()
                       if p.suffix.lower() in (".png", ".jpg", ".mp4", ".mov"))
    except OSError:
        return
    def due(n, f):
        return f not in sent_before[n] and (n != "iphone" or f[:10] >= SCANS_FROM)
    sent_before = {n: set(state.get(f"scans_{n}", [])) for n in DEVICES}
    wanting = {n: [f for f in names if due(n, f)] for n in DEVICES}
    wanting = {n: files for n, files in wanting.items() if files}
    if not wanting:
        return
    status = device_status()
    started = time.time()
    for name, files in wanting.items():
        if status.get(name) != "available":
            continue
        sent = state.setdefault(f"scans_{name}", [])
        count = 0
        for file in files:
            if time.time() - started > SCAN_BUDGET_SECONDS:
                break
            code, out = run(["xcrun", "devicectl", "device", "copy", "to", "--device", DEVICES[name],
                             "--source", str(SCANS / file), "--destination", f"Documents/DeliveredScans/{file}",
                             "--domain-type", "appDataContainer", "--domain-identifier", IOS_BUNDLE], timeout=180)
            if code:
                log(f"{name}: scan copy stopped at {file} ({out.strip().splitlines()[-1] if out.strip() else 'failed'})")
                break
            sent.append(file)
            count += 1
        if count:
            log(f"{name}: {count} scans delivered")


FAMILY_SOURCE = "iphone"
FAMILY_EXPORT = "Documents/ontrack-family-v1.json"
FAMILY_INBOX = "Documents/ontrack-family-inbox-v1.json"


def relay_family(state):
    """James's twins section (Shared/FamilyMirror.swift): copy it from his iPhone, then to every other phone."""
    others = [n for n in DEVICES if n not in ("iphone", "ipad")]
    if not others:
        return
    status = device_status()
    cached = ROOT / "family.json"
    if status.get(FAMILY_SOURCE) == "available":
        incoming = ROOT / "family.new"
        code, _ = run(["xcrun", "devicectl", "device", "copy", "from", "--device", DEVICES[FAMILY_SOURCE],
                       "--source", FAMILY_EXPORT, "--destination", str(incoming),
                       "--domain-type", "appDataContainer", "--domain-identifier", IOS_BUNDLE], timeout=120)
        try:
            if code == 0 and json.loads(incoming.read_bytes()).get("version") == 1:
                incoming.replace(cached)
        except (OSError, ValueError):
            pass
    try:
        data = cached.read_bytes()
    except OSError:
        return
    stamp = hashlib.sha256(data).hexdigest()[:16]
    for name in others:
        if state.get(f"family_{name}") == stamp or status.get(name) != "available" or not state.get(name):
            continue
        code, out = run(["xcrun", "devicectl", "device", "copy", "to", "--device", DEVICES[name],
                         "--source", str(cached), "--destination", FAMILY_INBOX,
                         "--domain-type", "appDataContainer", "--domain-identifier", IOS_BUNDLE], timeout=120)
        if code == 0:
            state[f"family_{name}"] = stamp
            log(f"{name}: twins section synced from James ({stamp[:7]})")


def deliver_mac(state, head):
    if state.get("mac") == head or recently_failed(state, "mac", head):
        return
    code, out = run(["xcodebuild", "-project", "Mac/OnTrackMac.xcodeproj", "-scheme", "OnTrackMac",
                     "-configuration", "Debug", "-destination", "platform=macOS",
                     "-derivedDataPath", str(DERIVED / "mac"), "-allowProvisioningUpdates",
                     "build"], cwd=SRC, timeout=3600)
    if code:
        record_failure(state, "mac", head, "Mac build", out)
        return
    clear_failure(state, "mac")
    built = DERIVED / "mac/Build/Products/Debug" / MAC_APP.name
    staged = MAC_APP.with_name(MAC_APP.name + ".new")
    shutil.rmtree(staged, ignore_errors=True)
    code, out = run(["ditto", str(built), str(staged)])
    if code:
        log("Mac stage failed: " + out.strip())
        return
    was_running = run(["pgrep", "-x", "On Track for Mac"])[0] == 0
    if was_running:
        run(["osascript", "-e", 'tell application "On Track for Mac" to quit'])
        time.sleep(3)
    old = MAC_APP.with_name(MAC_APP.name + ".old")
    shutil.rmtree(old, ignore_errors=True)
    if MAC_APP.exists():
        MAC_APP.rename(old)
    staged.rename(MAC_APP)
    shutil.rmtree(old, ignore_errors=True)
    run(["open", "-g", str(MAC_APP)])
    state["mac"] = head
    log(f"mac: {head[:7]} installed")


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / "lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return
        config = load(CONFIG, {})
        repo = config.get("repo", str(Path.home() / "OnTrack"))
        global BRANCH
        BRANCH = config.get("branch", BRANCH)
        DEVICES.update(config.get("devices", {}))
        QUIET.update(config.get("quiet", []))
        HOLD.update(config.get("hold", []))
        state = load(STATE, {})
        head = sync_source(repo)
        if not head:
            return
        if "--status" in sys.argv:
            print(json.dumps({"head": head, **state}, indent=2))
            return
        push_reads(state)
        push_scans(state)
        relay_family(state)
        save_state(state)
        if all(state.get(t) == head for t in ("mac", *(n for n in DEVICES if n not in HOLD))):
            return
        if not run_tests(state, head):
            save_state(state)
            return
        deliver_mac(state, head)
        save_state(state)
        if any(state.get(n) != head for n in DEVICES if n not in HOLD):
            status = device_status()
            for name in DEVICES:
                if status.get(name) == "available" and needs_registration(state, name, head):
                    build_ios(state, head, register=name)
                    save_state(state)
            if not build_ios(state, head):
                save_state(state)
                return
            for name in DEVICES:
                if name in HOLD:
                    continue
                if state.get(name) != head and status.get(name) == "available":
                    deliver_device(state, head, name)
                elif state.get(name) != head and state.get(f"pending_{name}") != head:
                    log(f"{name}: install pending at {head[:7]} (not connected)")
                    state[f"pending_{name}"] = head
        save_state(state)


if __name__ == "__main__":
    main()
