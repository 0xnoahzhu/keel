#!/usr/bin/env python3
"""For the copies of a rehearsal: what Settings > Connection of the copy says. It touches gateway.json of the copy and nothing else.

rehearse.py gateway HOME PORT read|orders   the mock gateway of this Mac at this port, reading only or not
rehearse.py simulated HOME                  the simulated market; what else stands in the file stays"""
import json
import os
import sys

PLACE = 'Library/Application Support/Keel/config/gateway.json'


def write(home, change):
    place = os.path.join(home, PLACE)
    try:
        with open(place, encoding='utf8') as f:
            choice = json.load(f)
    except FileNotFoundError:
        if change['market'] == 'simulated':
            return
        choice = {}
    choice.update(change)
    os.makedirs(os.path.dirname(place), mode=0o700, exist_ok=True)
    with os.fdopen(os.open(place + '.new', os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w', encoding='utf8') as f:
        json.dump(choice, f)
    os.rename(place + '.new', place)


if len(sys.argv) == 5 and sys.argv[1] == 'gateway' and sys.argv[4] in ('read', 'orders'):
    write(sys.argv[2], {'schemaVersion': 1, 'market': 'gateway', 'host': '127.0.0.1', 'port': int(sys.argv[3]), 'clientId': 41, 'isReadOnly': sys.argv[4] == 'read'})
elif len(sys.argv) == 3 and sys.argv[1] == 'simulated':
    write(sys.argv[2], {'market': 'simulated'})
else:
    sys.exit(__doc__)
