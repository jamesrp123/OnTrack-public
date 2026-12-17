#!/usr/bin/env python3
"""Owner-private reviewed email tasks for On Track. No Gmail credentials or sending."""
import argparse
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import re
import sys
import tempfile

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

ACCOUNT = PERSONAL.get('emailAccount', 'you@example.edu')
ROOT = Path.home() / 'Library/Application Support/OnTrack/Email'
MAC = Path.home() / 'Library/Group Containers/33U62D4LL2.ontrack.mac'
SNAPSHOT = 'ontrack-email-v1.json'
FEEDBACK = 'ontrack-email-feedback-v1.json'
MAX_BYTES = 2_000_000


def now():
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec='seconds').replace('+00:00', 'Z')


def atomic(path, value):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as f:
        json.dump(value, f, sort_keys=True, ensure_ascii=False)
        f.flush(); os.fsync(f.fileno()); name = f.name
    os.chmod(name, 0o600)
    os.replace(name, path)


def read(path, default):
    try:
        if path.is_symlink() or path.stat().st_size > MAX_BYTES:
            raise ValueError('Invalid private email file')
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default


def string(value, limit):
    if not isinstance(value, str) or len(value) > limit or '\x00' in value:
        raise ValueError('Invalid text field')
    return value


def identifier(value):
    if not isinstance(value, str) or not re.fullmatch('[a-fA-F0-9]{8,40}', value):
        raise ValueError('Invalid Gmail ID')
    return value


def timestamp(value):
    string(value, 40)
    parsed = dt.datetime.fromisoformat(value.replace('Z', '+00:00'))
    if parsed.tzinfo is None or parsed > dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=5):
        raise ValueError('Invalid review timestamp')
    return parsed.astimezone(dt.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')


def card(value):
    allowed = {'messageId', 'threadId', 'subject', 'from', 'summary', 'kind', 'reviewedAt', 'reviewedNonclinical', 'draft', 'actionURL', 'actionTitle'}
    if set(value) - allowed or value.get('reviewedNonclinical') is not True:
        raise ValueError('Only explicitly reviewed nonclinical cards are accepted')
    if value['kind'] not in {'action', 'waiting', 'reference', 'urgent'}:
        raise ValueError('Invalid card kind')
    result = dict(messageId=identifier(value['messageId']), threadId=identifier(value['threadId']),
                subject=string(value['subject'], 300), **{'from': string(value['from'], 250)},
                summary=string(value['summary'], 2200), kind=value['kind'], reviewedAt=timestamp(value['reviewedAt']))
    if value.get('actionURL') is not None:
        from urllib.parse import urlsplit
        url = urlsplit(value['actionURL'])
        if url.scheme != 'https' or url.netloc not in {'accountsetup.tgh.org', 'link.tgh.org'} or url.query or url.fragment:
            raise ValueError('Only reviewed public TGH setup links are supported')
        result['actionURL'] = value['actionURL']
        result['actionTitle'] = string(value.get('actionTitle', 'Open task'), 60)
    if value.get('draft') is not None:
        draft = value['draft']
        if set(draft) != {'to', 'cc', 'subject', 'body'}:
            raise ValueError('Invalid proposed draft')
        result['draft'] = {k: string(v, 5000 if k == 'body' else 500) for k, v in draft.items()}
    return result


def merge_feedback(state, packet):
    if packet.get('version') != 1 or packet.get('account') != ACCOUNT:
        return
    cards = {c['messageId']: c for c in state['cards']}
    existing = {e['id']: e for e in state['feedback']}
    for event in packet.get('events', [])[:10000]:
        try:
            if set(event) - {'id', 'messageId', 'threadId', 'field', 'value', 'at', 'origin'}:
                continue
            if not re.fullmatch('[A-Za-z0-9-]{8,80}', event['id']):
                continue
            source = cards.get(event['messageId'])
            if not source or event['threadId'] != source['threadId']:
                continue
            field, value = event['field'], event['value']
            if field == 'importance' and value not in {'important', 'notImportant', 'default'}:
                continue
            if field == 'status' and value not in {'todo', 'done', 'waiting'}:
                continue
            if field not in {'importance', 'status'}:
                continue
            entry = {**event, 'at': timestamp(event['at']), 'origin': string(event['origin'], 80)}
            if entry['origin'] != 'james-ontrack':
                continue
            if event['id'] in existing and existing[event['id']] != entry:
                continue
            existing.setdefault(event['id'], entry)
        except (KeyError, TypeError, ValueError):
            continue
    state['feedback'] = sorted(existing.values(), key=lambda e: (e['at'], e['id']))[-4000:]


def sync_local(state):
    merge_feedback(state, read(MAC / FEEDBACK, {}))
    for path in sorted((ROOT / 'incoming').glob('*.json')) if (ROOT / 'incoming').exists() else []:
        merge_feedback(state, read(path, {}))


def output(state):
    packet = {k: state[k] for k in ['version', 'account', 'cards', 'summaries', 'feedback']}
    packet['updatedAt'] = state.get('updatedAt', now())
    atomic(ROOT / SNAPSHOT, packet)
    if MAC.is_dir():
        atomic(MAC / SNAPSHOT, packet)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['profile', 'publish', 'pending', 'ack', 'status', 'sync', 'preferences'])
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True); ROOT.chmod(0o700)
    with (ROOT / 'email.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = read(ROOT / 'state.json', dict(version=1, account=ACCOUNT, cards=[], summaries=[], feedback=[], acknowledged=[]))
        if state.get('account') != ACCOUNT:
            raise ValueError('Account mismatch')
        sync_local(state)
        data = json.load(sys.stdin) if args.command in {'profile', 'publish', 'ack'} else {}
        if args.command == 'profile':
            if data != {'account': ACCOUNT}:
                raise ValueError(f'Gmail profile must be exactly {ACCOUNT}')
            state['profileVerifiedAt'] = now()
            result = dict(account=ACCOUNT, verifiedAt=state['profileVerifiedAt'])
        elif args.command == 'publish':
            verified = state.get('profileVerifiedAt')
            if not verified or dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(verified.replace('Z', '+00:00')) > dt.timedelta(minutes=15):
                raise ValueError('Fresh connected Gmail profile verification required')
            if set(data) - {'account', 'cards', 'summary'} or data.get('account') != ACCOUNT:
                raise ValueError('Invalid publication')
            incoming = data.get('cards', [])
            if len(incoming) > 100:
                raise ValueError('Publication is bounded to 100 reviewed cards')
            cards = {c['messageId']: c for c in state['cards']}
            for c in incoming:
                c = card(c)
                if c['messageId'] not in cards or c['reviewedAt'] >= cards[c['messageId']]['reviewedAt']:
                    cards[c['messageId']] = c
            state['cards'] = sorted(cards.values(), key=lambda c: (c['reviewedAt'], c['messageId']), reverse=True)[:250]
            if 'summary' in data:
                s = data['summary']
                if set(s) != {'id', 'title', 'text', 'at', 'coverage'}:
                    raise ValueError('Invalid summary fields')
                s = {k: timestamp(v) if k == 'at' else string(v, 6000 if k == 'text' else 1200) for k, v in s.items()}
                summaries = {x['id']: x for x in state['summaries']}
                summaries[s['id']] = s
                state['summaries'] = sorted(summaries.values(), key=lambda x: x['at'], reverse=True)[:8]
            state['updatedAt'] = now()
            result = dict(published=True, cards=len(state['cards']), summaries=len(state['summaries']))
        elif args.command == 'pending':
            result = dict(account=ACCOUNT, events=[e for e in state['feedback'] if e['id'] not in state['acknowledged']][:5])
        elif args.command == 'preferences':
            latest = {}
            for event in state['feedback']:
                latest.setdefault(event['threadId'], {})[event['field']] = {k: event[k] for k in ['messageId', 'value', 'at']}
            result = dict(account=ACCOUNT, threads=latest)
        elif args.command == 'ack':
            if set(data) != {'ids'} or not isinstance(data['ids'], list) or len(data['ids']) > 5:
                raise ValueError('Acknowledge at most five reviewed feedback events')
            valid = {e['id'] for e in state['feedback']}
            if any(e not in valid for e in data['ids']):
                raise ValueError('Unknown feedback ID')
            state['acknowledged'] = sorted(set(state['acknowledged']) | set(data['ids']))
            result = dict(acknowledged=len(data['ids']))
        else:
            result = dict(account=ACCOUNT, cards=len(state['cards']), summaries=len(state['summaries']),
                          pending=sum(e['id'] not in state['acknowledged'] for e in state['feedback']))
        atomic(ROOT / 'state.json', state)
        output(state)
        print(json.dumps(result))

if __name__ == '__main__':
    try:
        main()
    except (KeyError, TypeError, ValueError, OSError) as e:
        print(json.dumps({'error': str(e)})); sys.exit(1)
