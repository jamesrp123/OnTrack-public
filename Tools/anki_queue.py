"""Reconcile the paired iPhone's study assignments with the local Zanki collection."""
import argparse
import datetime
import fcntl
import html
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
from zoneinfo import ZoneInfo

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

DEVICE = PERSONAL.get("devices", {}).get("iphone", "")
APP = "com.jamesplumb.ontrack"
ROOT = Path.home() / "Library/Application Support/OnTrack/AnkiQueue"
STATE = ROOT / "queue.json"


def api(action, **params):
    data = json.dumps(dict(action=action, version=6, params=params)).encode()
    request = urllib.request.Request("http://127.0.0.1:8765", data=data,
                                     headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=90) as response:
        answer = json.load(response)
    if answer["error"]:
        raise RuntimeError(f"{action}: {answer['error']}")
    return answer["result"]


def cards(query):
    return set(api("findCards", query=query))


def write_json(path, value):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, sort_keys=True))
    tmp.replace(path)


def transfer(direction, name, path):
    remote = "Documents/" + name
    src, dest = (remote, str(path)) if direction == "from" else (str(path), remote)
    subprocess.run(["/usr/bin/xcrun", "devicectl", "device", "copy", direction,
                    "--device", DEVICE, "--domain-type", "appDataContainer", "--domain-identifier", APP,
                    "--source", src, "--destination", dest, "--timeout", "20", "--quiet"], check=True)


def fetch_plan():
    with tempfile.TemporaryDirectory(dir=ROOT) as scratch:
        path = Path(scratch) / "plan.json"
        transfer("from", "anki-queue-plan.json", path)
        plan = json.loads(path.read_text())
    if plan.get("profile") != "Zanki" or plan.get("date") != datetime.date.today().isoformat():
        raise RuntimeError("Waiting for today's James reading plan on the paired iPhone.")
    if not 0 <= plan["dailyLimit"] <= 50 or not 5 <= plan["dueLimit"] <= 500:
        raise RuntimeError("Invalid queue limits")
    if plan.get("schemaVersion") != 2:
        raise RuntimeError("Waiting for the assignment-aware On Track iPhone build.")
    if not isinstance(plan["reviewsOnly"], bool):
        raise RuntimeError("Missing re-entry policy")
    return plan


def open_anki():
    try:
        profile = api("getActiveProfile")
    except OSError:
        subprocess.run(["/usr/bin/open", "-gj", "-a", "Anki"], check=True)
        for _ in range(20):
            time.sleep(1)
            try:
                profile = api("getActiveProfile")
                break
            except OSError:
                continue
        else:
            raise RuntimeError("Waiting for AnkiConnect on the Mac")
    if profile != "Zanki":
        raise RuntimeError("Waiting for the Zanki profile")
    if api("guiReviewActive"):
        raise RuntimeError("Waiting for the desktop review session to finish")


def deck_query(name):
    if not name or '"' in name or '\\' in name or '*' in name:
        raise RuntimeError("Invalid deck name")
    return '"deck:' + name + '"'


def words(text):
    return set(re.findall(r"[a-z][a-z0-9-]{2,}", html.unescape(re.sub("<[^>]*>", " ", text)).lower())) - {
        "the", "and", "for", "with", "from", "patients", "guideline", "recommendations", "management"
    }


def card_details(ids):
    ordered = sorted(ids)
    for offset in range(0, len(ordered), 80):
        yield from api("cardsInfo", cards=ordered[offset:offset + 80])


def outside_state(scope):
    return cards("") - scope, cards("-is:suspended") - scope


def sync_and_check_outside(expected):
    api("sync")
    if api("getActiveProfile") != "Zanki":
        raise RuntimeError("Profile changed during sync")
    if outside_state(cards(deck_query("Cardio Anki"))) != expected:
        raise RuntimeError("Anki sync changed cards outside Cardio Anki; queue verification stopped")


def cited_sections(card):
    source = card["fields"].get("Source", {}).get("value", "")
    plain = html.unescape(re.sub("<[^>]*>", " ", source))
    return {number for group in re.findall(r"\bsections?\s+([\d.,\s]+(?:and\s+[\d.]+)?)", plain, re.I)
            for number in re.findall(r"\d+(?:\.\d+)*", group)}


def rank(card, plan, previous):
    fields = card["fields"]
    get = lambda name: fields.get(name, {}).get("value", "")
    hints = words(" ".join(plan["sections"]))
    if plan["deck"].endswith(" — Acute Coronary Syndromes") and "1" in plan["numbers"]:
        hints.update({"initial", "diagnosis", "reperfusion", "antithrombotic", "invasive"})
    overlap = len(words(get("Header") + " " + get("Stage1Prompt")) & hints)
    return (not bool(cited_sections(card).intersection(plan["numbers"])), -overlap, card["cardId"] not in previous,
            card["due"], card["cardId"])


def study_progress(plan, ledger, required_now, matched):
    study_key = [
        plan["date"], plan["reviewsOnly"],
        sorted((row.get("assignmentTag") or "", row.get("deck") or "", row["number"])
               for row in plan["readings"]),
    ]
    # JSON round trips tuples as lists. Normalize the key before comparing it.
    study_key[2] = [list(row) for row in study_key[2]]
    previous = ledger.get("studyProgress", {})
    required = set(required_now)
    if previous.get("key") == study_key:
        required |= set(previous.get("required", [])) & matched
    cutoff = datetime.datetime.combine(datetime.date.fromisoformat(plan["date"]),
        datetime.time.min, tzinfo=ZoneInfo("America/New_York")).timestamp() * 1000
    now_ms = time.time() * 1000
    answered = set()
    ordered = sorted(required)
    for offset in range(0, len(ordered), 100):
        batch = ordered[offset:offset + 100]
        evidence = api("getReviewsOfCards", cards=batch)
        if not isinstance(evidence, dict) or not all(str(cid) in evidence for cid in batch):
            raise RuntimeError("Incomplete Anki review history")
        for cid in batch:
            if any(cutoff <= review["id"] <= now_ms and 1 <= review["ease"] <= 4
                   for review in evidence[str(cid)]):
                answered.add(cid)
    ledger["studyProgress"] = dict(key=study_key, required=ordered, complete=bool(required) and answered == required)
    return dict(required=len(required), answered=len(answered))


def reconcile(plan, ledger, preview):
    readings = plan.get("readings")
    if not isinstance(readings, list):
        raise RuntimeError("Waiting for the reading list from the updated iPhone app")
    names = set(api("deckNames"))
    if "Cardio Anki" not in names:
        raise RuntimeError("Cardio Anki root deck unavailable")
    groups = {}
    tags = set()
    for reading in readings:
        tag = reading.get("assignmentTag")
        if tag is not None:
            if not re.fullmatch(r"ontrack::(?:guideline|trial|podcast|echo)::[0-9a-f]{24}", tag):
                raise RuntimeError("Invalid assignment tag; queue held")
            tags.add(tag)
        deck = reading.get("deck")
        if deck is None:
            continue
        if not deck.startswith("Cardio Anki::") or deck not in names:
            raise RuntimeError("Reading deck missing or outside Cardio Anki; no changes")
        group = groups.setdefault(deck, dict(deck=deck, sections=[], numbers=[]))
        group["sections"].append(reading["section"])
        group["numbers"].append(reading["number"])

    scope = cards(deck_query("Cardio Anki"))
    if not scope or scope & cards("deck:filtered"):
        raise RuntimeError("Empty tree or cards in filtered study; waiting for stable home decks")
    by_deck = {}
    matched = set()
    for deck in groups:
        members = cards(deck_query(deck))
        if not members or not members <= scope:
            raise RuntimeError("Reading deck has no verified Cardio Anki membership")
        by_deck[deck] = list(card_details(members))
        if {c["cardId"] for c in by_deck[deck]} != members:
            raise RuntimeError("Incomplete card readback for reading deck")
        if any(c["deckName"] != deck and not c["deckName"].startswith(deck + "::") for c in by_deck[deck]):
            raise RuntimeError("Unexpected home deck in reading selection")
        numbers = groups[deck]["numbers"]
        by_deck[deck] = [card for card in by_deck[deck]
                         if "trial" in numbers or cited_sections(card).intersection(numbers)]
        matched.update(card["cardId"] for card in by_deck[deck])
    tagged = set().union(*(cards(deck_query("Cardio Anki") + " tag:" + tag) for tag in tags))
    if not tagged <= scope:
        raise RuntimeError("Tagged card outside verified Cardio Anki membership")
    additional = tagged - matched
    if additional:
        batch = list(card_details(additional))
        if {card["cardId"] for card in batch} != additional:
            raise RuntimeError("Incomplete card readback for tagged assignments")
        if any(card["deckName"] != "Cardio Anki" and not card["deckName"].startswith("Cardio Anki::") for card in batch):
            raise RuntimeError("Tagged card has an unexpected home deck")
        by_deck["tagged assignments"] = batch
        groups["tagged assignments"] = dict(deck="tagged assignments", sections=[], numbers=[])

    outside_ids = cards("") - scope
    active_all = cards("-is:suspended")
    outside = (outside_ids, active_all - scope)
    active = active_all & scope
    # Remember whether the gate itself parked a review card, so it can return with its reading.
    baseline = ledger.setdefault("cardioOriginalActive", {})
    unseen = scope - {int(key) for key in baseline}
    if not preview and unseen:
        baseline.update({str(cid): cid in active for cid in unseen})
        write_json(STATE, ledger)
    learned = {c["cardId"] for batch in by_deck.values() for c in batch if c["type"] != 0}
    parked = {cid for cid in learned if baseline.get(str(cid))}
    reviews = (learned & (active | parked | set(ledger.get("released", [])))) - cards("tag:leech")
    previous = set(ledger.get("chosen", [])) if ledger.get("lastPlan") == plan else set()
    queued_reviews = cards("is:due") & reviews
    due = len(queued_reviews)
    limit = max(0, plan["dailyLimit"] - len(cards("introduced:1") & scope))
    new = set()
    if not plan["reviewsOnly"] and due < plan["dueLimit"] and limit:
        eligible = cards(deck_query("Cardio Anki") + " is:new -tag:leech -tag:abim_review_suspended")
        # Alternate among the readings before taking a second card from the same one.
        ranked = []
        for position, (deck, batch) in enumerate(by_deck.items()):
            ordered = sorted((c for c in batch if c["cardId"] in eligible),
                             key=lambda c: rank(c, groups[deck], previous))
            ranked.extend((i, position, card["cardId"]) for i, card in enumerate(ordered))
        for _, _, cid in sorted(ranked):
            new.add(cid)
            if len(new) == limit:
                break
    target = reviews | new
    print(f"{plan['date']}: {len(new)} new, {len(reviews)} learning/review, {due} due; "
          f"{len(active-target)} to suspend, {len(target-active)} to unsuspend", flush=True)
    if preview:
        return
    if active - target:
        api("suspend", cards=sorted(active-target))
    if target - active:
        api("unsuspend", cards=sorted(target-active))
    readback = cards("-is:suspended")
    if readback & scope != target or (cards("") - scope, readback - scope) != outside:
        raise RuntimeError("Suspension readback changed; normal sync pending")
    ledger.update(lastPlan=plan, chosen=sorted(new), released=sorted(set(ledger.get("released", [])) | new | reviews),
                  receiptPending=True)
    write_json(STATE, ledger)
    sync_and_check_outside(outside)
    if cards("-is:suspended") & scope != target:
        raise RuntimeError("Post-sync selection changed; reconcile again")
    try:
        progress = study_progress(plan, ledger, queued_reviews | new, reviews | tagged | matched)
    except (RuntimeError, OSError, ValueError, KeyError, TypeError) as exc:
        print(f"Review verification pending: {exc}", file=sys.stderr)
        progress = None
    receipt = dict(plan=plan, newCount=len(new), reviewCount=len(reviews),
                   checkedAt=time.time(), progress=progress)
    path = ROOT / "receipt.json"
    write_json(path, receipt)
    transfer("to", "anki-queue-receipt.json", path)
    ledger.update(checkedAt=time.time(), receiptPending=False)
    write_json(STATE, ledger)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", action="store_true")
    parser.add_argument("--scheduled", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / "queue.lock").open("a") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        plan = fetch_plan()
        ledger = json.loads(STATE.read_text()) if STATE.exists() else {}
        progress = ledger.get("studyProgress", {})
        interval = 120 if progress.get("required") and not progress.get("complete") else 600
        if (args.scheduled and ledger.get("lastPlan") == plan and not ledger.get("receiptPending")
                and time.time() - ledger.get("checkedAt", 0) < interval):
            return
        open_anki()
        if not args.preview:
            sync_and_check_outside(outside_state(cards(deck_query("Cardio Anki"))))
        reconcile(plan, ledger, args.preview)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
