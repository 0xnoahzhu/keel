#!/usr/bin/env python3
"""The coordinator's check of the snapshot pictures.
usage: check-snapshots.py <snapshots.tsv> <folder with the pictures> <milestone id>
Every screen listed in the table must exist as <name>-light.png and <name>-dark.png, must not be blank,
and light must differ from dark. The milestone named must have registered its screens (or "<id><TAB>-")."""
import os
import sys
from PIL import Image, ImageStat

tsv, folder, current = sys.argv[1], sys.argv[2], sys.argv[3]
if not os.path.exists(tsv):
    print('docs/dev/snapshots.tsv does not exist')
    sys.exit(1)
bad, names, mine = [], [], False
for line in open(tsv, encoding='utf8'):
    parts = line.rstrip('\n').split('\t')
    if len(parts) < 2 or parts[0].startswith('#'):
        continue
    if parts[0] == current:
        mine = True
    if parts[1].strip() != '-':
        names.append((parts[0], parts[1].strip()))
if not mine:
    bad.append(f'{current}: no line in docs/dev/snapshots.tsv (register the screens of this milestone, or "{current}<TAB>-" if it has none)')
for ms, name in names:
    lum = {}
    for mode in ('light', 'dark'):
        f = os.path.join(folder, f'{name}-{mode}.png')
        if not os.path.exists(f):
            bad.append(f'{ms}: {name}-{mode}.png was not written')
            continue
        try:
            im = Image.open(f).convert('RGB')
        except Exception as e:  # unreadable picture
            bad.append(f'{ms}: {name}-{mode}.png cannot be read ({e})')
            continue
        if im.size[0] < 300 or im.size[1] < 200:
            bad.append(f'{ms}: {name}-{mode}.png is only {im.size[0]} x {im.size[1]} px')
        small = im.resize((240, 150))
        colours = small.getcolors(240 * 150) or []
        if len(colours) < 24:
            bad.append(f'{ms}: {name}-{mode}.png looks blank ({len(colours)} colours)')
        lum[mode] = sum(ImageStat.Stat(small).mean) / 3
    if len(lum) == 2 and lum['light'] - lum['dark'] < 20:
        bad.append(f'{ms}: {name}: light and dark look the same (mean brightness {lum["light"]:.0f} and {lum["dark"]:.0f})')
print(f'{len(names)} screen(s) listed, {len(bad)} problem(s)')
for b in bad[:60]:
    print(' -', b)
sys.exit(1 if bad else 0)
