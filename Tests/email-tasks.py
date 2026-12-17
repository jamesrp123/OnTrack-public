"""Synthetic email-task isolation, merge and preservation checks. No provider calls."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
spec = importlib.util.spec_from_file_location('email_bridge', Path(__file__).parents[1] / 'Tools/email_bridge.py')
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)

class EmailTests(unittest.TestCase):
    def setUp(self):
        self.card = dict(messageId='abcdef1234567890', threadId='abcdef0000000000', subject='Synthetic task',
                         **{'from': 'Synthetic sender'}, summary='Review a synthetic task', kind='action',
                         reviewedAt='2026-12-01T12:00:00Z', reviewedNonclinical=True)
        self.state = dict(cards=[b.card(self.card)], feedback=[])
    def event(self, **kw):
        return dict(id='synthetic-event-123', messageId=self.card['messageId'], threadId=self.card['threadId'],
                    field='importance', value='important', at='2026-12-01T13:00:00.123Z', origin='james-ontrack', **kw)
    def packet(self, event):
        return dict(version=1, account=b.ACCOUNT, events=[event])
    def test_no_raw_fields_or_unreviewed_cards(self):
        for item in [{**self.card, 'body': 'inbound'}, {**self.card, 'reviewedNonclinical': False}]:
            with self.assertRaises(ValueError): b.card(item)
    def test_activation_links_never_export_private_parameters(self):
        for url in ['https://accountsetup.tgh.org/?token=private', 'https://accountsetup.tgh.org@evil.example/', 'http://accountsetup.tgh.org/']:
            with self.assertRaises(ValueError): b.card({**self.card,'actionURL':url})
        self.assertEqual(b.card({**self.card,'actionURL':'https://accountsetup.tgh.org/'})['actionTitle'],'Open task')
    def test_wrong_account_or_origin_cannot_teach(self):
        b.merge_feedback(self.state, {**self.packet(self.event()), 'account': 'someone@example.com'})
        event=self.event();event['origin']='email-body'
        b.merge_feedback(self.state, self.packet(event))
        self.assertEqual(self.state['feedback'], [])
    def test_replay_is_idempotent_and_preserves_milliseconds(self):
        b.merge_feedback(self.state, self.packet(self.event()))
        b.merge_feedback(self.state, self.packet(self.event()))
        self.assertEqual(len(self.state['feedback']), 1)
        self.assertEqual(self.state['feedback'][0]['at'], '2026-12-01T13:00:00.123Z')
    def test_unknown_thread_and_send_commands_rejected(self):
        for changes in [dict(threadId='0000000012345678'), dict(field='send',value='yes'),dict(body='untrusted')]:
            e=self.event();e.update(changes);b.merge_feedback(self.state,self.packet(e))
        self.assertEqual(self.state['feedback'], [])
    def test_new_card_does_not_overwrite_existing_feedback(self):
        b.merge_feedback(self.state,self.packet(self.event()))
        self.state['cards']=[b.card({**self.card,'summary':'Updated review'})]
        self.assertEqual(self.state['feedback'][0]['value'],'important')
    def test_private_atomic_files_and_readback(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'email.json';b.atomic(path,self.state)
            self.assertEqual(b.read(path,{}),self.state)
            self.assertEqual(path.stat().st_mode & 0o777,0o600)
    def test_phone_transport_requires_james_marker(self):
        spec=importlib.util.spec_from_file_location('relay',Path(__file__).parents[1]/'Tools/checkoff_relay.py')
        relay=importlib.util.module_from_spec(spec);spec.loader.exec_module(relay)
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);email=root/'Library/Application Support/OnTrack/Email';email.mkdir(parents=True)
            (email/relay.SNAPSHOT if hasattr(relay,'SNAPSHOT') else email/'ontrack-email-v1.json').write_text('{}')
            calls=[]
            def transfer(device,direction,name,local):
                calls.append((direction,name))
                local.write_text(json.dumps({'owner':'other','version':'1'}))
            with patch.object(Path,'home',return_value=root),patch.object(relay,'DEVICES',{'phone':'test'}),patch.object(relay,'transfer',side_effect=transfer):
                relay.relay_email(root)
            self.assertEqual(calls,[('from','ontrack-email-owner-v1.json')])

if __name__ == '__main__': unittest.main()
