#!/usr/bin/env python3
"""For copies of the app on a real IB Gateway. It never prints the address, and takes none as an argument.

real.py prepare PERSON HOME   writes the choice of the person at this Mac, the folder PERSON, into the home of a copy: client number 42,
                              reading only. gateway.json is the only file it reads there
real.py clean HOME            copies standard input to standard output without the address and without account numbers"""
import json
import os
import re
import sys

PLACE = 'Library/Application Support/Keel/config/gateway.json'
CLIENT = 42


def read(home):
    try:
        with open(os.path.join(home, PLACE), encoding='utf8') as f:
            choice = json.load(f)
    except FileNotFoundError:
        sys.exit('no IB Gateway is set in Settings > Connection of the Keel of this Mac')
    except (OSError, ValueError):
        sys.exit('gateway.json cannot be read')
    if not isinstance(choice, dict) or not isinstance(choice.get('host'), str) or not choice['host'].strip():
        sys.exit('gateway.json has no address')
    if not isinstance(choice.get('port'), int):
        sys.exit('gateway.json has no port')
    return choice


def the_key(choice, name, pattern):
    """The file belongs to the app (H02). When a key cannot be told for certain, no copy is opened."""
    keys = [k for k in choice if re.search(pattern, k, re.I)]
    if len(keys) != 1:
        sys.exit(f'gateway.json does not say its {name} as this script expects: look into real.py')
    return keys[0]


def prepare(person, home):
    choice = read(person)
    choice.pop('market', None)   # an earlier Keel wrote one; since A112 there is only IB Gateway
    choice[the_key(choice, 'client number', 'client')] = CLIENT
    choice[the_key(choice, 'switch for reading only', 'read.?only|view.?only')] = True
    place = os.path.join(home, PLACE)
    os.makedirs(os.path.dirname(place), mode=0o700, exist_ok=True)
    if os.path.exists(place):
        os.remove(place)
    with os.fdopen(os.open(place, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'w', encoding='utf8') as f:
        json.dump(choice, f)


def clean(home):
    host = re.compile(re.escape(read(home)['host'].strip()), re.I)
    account = re.compile(r'(?<![A-Za-z0-9])[A-Z]{1,3}[0-9]{5,10}(?![A-Za-z0-9])')
    for line in sys.stdin.buffer:
        sys.stdout.write(account.sub('(account)', host.sub('(gateway)', line.decode('utf8', 'replace'))))


if len(sys.argv) == 4 and sys.argv[1] == 'prepare':
    prepare(sys.argv[2], sys.argv[3])
elif len(sys.argv) == 3 and sys.argv[1] == 'clean':
    clean(sys.argv[2])
else:
    sys.exit(__doc__)
