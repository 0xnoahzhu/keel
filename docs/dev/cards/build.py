#!/usr/bin/env python3
"""Makes the pages of the result cards (PLAN.md, A61) out of the approved design: one file for each of the 30 styles.

  python3 docs/dev/cards/build.py <folder of the design> [--only 1,4,9,...] [--out <scratch folder>]

The folder is the one that make.py of the design leaves behind: built/cards.html, built/cards.css, built/cards.js and thumbs/.
It writes Sources/KeelApp/Resources/Cards/s<n>.html and the small pictures t<n>-en.jpg and t<n>-zh.jpg, and puts the words of the
drawings into both Localizable.strings, between the two lines that name this file. With --only it writes only the named styles
and leaves every other style's pages, thumbnails, words and line order untouched. With --out it writes the generated files and
updated language-file copies into that folder instead of Sources/. It is run by hand, when the design has changed; card.js beside
the pages is written by hand and stays. No Chinese stands in the pages or here: a page asks Keel for its words.
"""
import argparse, html, json, os, re, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = ROOT + '/Sources/KeelApp/Resources/Cards/'
STRINGS = ROOT + '/Sources/KeelCore/Resources/%s.lproj/Localizable.strings'
FIRST, LAST = '/* A61: words in the drawings of the cards, written by docs/dev/cards/build.py */', '/* A61: end of the words in the drawings */'
OTHER = re.compile('[\u2e80-\u9fff\uff00-\uffef]')
POLICY = "default-src 'none'; script-src keel-card:; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'"
PAGE = '''<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="%(policy)s">
<title>%(name)s</title>
<style>
html,body{margin:0;height:100%%;overflow:hidden;background:transparent;cursor:default}
.keel .cd-box.cd-box{left:28px;top:57px}
.keel.still .cd-box .hold.hold{transform:none!important;box-shadow:var(--in,none)!important;filter:none!important}
.keel.still .hold .h-near{translate:none!important}
%(css)s</style></head>
<body class="keel"><div class="cd-box cd-%(n)d" id="stage" role="img"></div>
<template id="card">%(card)s</template>
<script type="application/json" id="style">%(style)s</script>
<script src="card.js"></script></body></html>
'''

# The cards were approved as Chromium draws them. It knows no font by the name ui-rounded and takes the next one, and it does not widen the
# digits of the system font; WebKit does both, which left a hole behind the plus. So the pages name the font that was seen, and no figures.
SEEN = [
    ('ui-rounded,"SF Pro Rounded","Arial Rounded MT Bold"', '"Arial Rounded MT Bold",ui-rounded'),
    ('ui-rounded,"SF Pro Rounded","PingFang SC"', '"PingFang SC"'),
    (';font-variant-numeric:tabular-nums lining-nums', ''), (';font-variant-numeric:tabular-nums', ''),
]

# Words of the drawings that were corrected after the design was approved (PLAN.md, A81): what the design says, and what Keel says.
# A Chinese word stands here with the \u escapes of its characters.
CORRECTED = {"Ship's log": 'Ship\u2019s log'}

# Explicit drawn-word order when a style adds, removes or moves drawn words in the page:
# maps style number -> list of (new_key, design_english, previous_key_or_None) in page order.
# Without a matching entry here, build.py stops when a style's drawn word count or order changes so kept()
# can never leave an older word on the wrong key; earlier corrections (A81, A103) follow their word.
DRAWN_ASSIGNMENT = {
    3: [
        ('t0', "Ship's log", 't0'),
        ('t1', 'FULL HOLD', 't1'),
        ('t2', 'CALM SEA', None),
        ('t3', 'SAFE HARBOR', 't2'),
    ],
}


def as_seen(text):
    for drawn, seen in SEEN: text = text.replace(drawn, seen)
    left = re.search(r'ui-rounded[^;}]*Arial|tabular-nums', text)
    if left: sys.exit('a font or its figures are written in another way: ' + left.group(0))
    return text


# Measured in the page of the app: a few words of the quiet styles had a little less contrast than 4.5 : 1 (16's lighter metallic ground in
# square30-b also drops footer labels and the 20px semi-bold loss amount below 4.5 : 1). 1 and 5: card.js fills in the name of the company
# in a span of its own, which has to take the size that was worked out for it.
REPAIRS = {
    1: '.qc1-sym>span>span{font-size:inherit}', 5: '.qc5-sym>span>span{font-size:inherit}',
    16: '.keel .qc16-sym em,.keel .qc16-amt em,.keel .qc16-f i,.keel .qc16-f em{color:#C6C9D1}.keel .qc16-loss{--res:#FA9990}',
    18: '.keel .qc18-sym em{color:#B4BECF}',
    30: '.keel .qc30-tg{opacity:1}',
}


def end_of(text, start):
    """the end of the <sc-if> that begins at start"""
    depth = 0
    for m in re.finditer(r'<(/?)sc-if\b[^>]*>', text[start:]):
        depth += -1 if m.group(1) else 1
        if depth == 0: return start + m.end()
    sys.exit('an <sc-if> has no end')


def quoted(text):
    return text.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')


def parse_block(text):
    """returns the existing (key, quoted_value) pairs inside the A61 block in file order"""
    if FIRST not in text: return []
    part = text[text.index(FIRST) + len(FIRST):text.index(LAST)]
    return re.findall(r'^"(cards\.[^"]+)" = "(.*)";$', part, re.M)


def style_of_key(key):
    m = re.match(r'^cards\.(?:words|drawn)\.(\d+)\.', key)
    return int(m.group(1)) if m else None


def resolve_drawn(n, new_drawn, old_en_list, old_zh_list):
    """guards against drawn-word count or order drift and keeps earlier corrections (A81, A103) with their word"""
    old_en = dict(old_en_list)
    old_zh = dict(old_zh_list)
    old_keys = [k for k, _ in old_en_list]
    new_keys = [k for k, _, _ in new_drawn]
    def_en = {k: quoted(CORRECTED.get(e, e)) for k, e, _ in new_drawn}
    def_zh = {k: quoted(CORRECTED.get(c, c)) for k, _, c in new_drawn}

    if not old_keys:
        return [(k, def_en[k], def_zh[k]) for k, _, _ in new_drawn]

    keys_changed = old_keys != new_keys or old_keys != [k for k, _ in old_zh_list]
    order_changed = False
    if not keys_changed:
        for k in new_keys:
            en_same = def_en[k] == old_en.get(k)
            zh_same = def_zh[k] == old_zh.get(k)
            if en_same and zh_same: continue
            moved = any(
                ok != k and (def_en[k] == old_en.get(ok) or def_zh[k] == old_zh.get(ok))
                and (old_en.get(ok) != def_en.get(ok) or old_zh.get(ok) != def_zh.get(ok))
                for ok in old_keys
            )
            if moved or (not en_same and not zh_same):
                order_changed = True
                break

    if keys_changed or order_changed:
        spec = DRAWN_ASSIGNMENT.get(n)
        actual = [(k, e) for k, e, _ in new_drawn]
        if not spec or [(k, e) for k, e, _ in spec] != actual:
            sys.exit(
                'style %d: drawn words changed in number or order; add DRAWN_ASSIGNMENT[%d] to confirm.\n'
                '  existing: %s\n'
                '  design:   %s' % (n, n, old_en_list, actual)
            )
        # Match each new word to its previous key by word (English or Chinese) first, falling back to old_hint
        # if both languages were hand-corrected earlier; new words (old_hint None) never inherit an old slot.
        claimed = set()
        source = {}
        for k, _, old_hint in spec:
            match = None
            candidates = [ok for ok in old_keys if ok not in claimed]
            for ok in ([old_hint] if old_hint in candidates else []) + [x for x in candidates if x != old_hint]:
                if old_en.get(ok) == def_en[k] and old_zh.get(ok) == def_zh[k]:
                    match = ok; break
            if match is None:
                for ok in ([old_hint] if old_hint in candidates else []) + [x for x in candidates if x != old_hint]:
                    if old_en.get(ok) == def_en[k] or old_zh.get(ok) == def_zh[k]:
                        match = ok; break
            if match is None and old_hint is not None and old_hint in candidates:
                match = old_hint
            if match is not None: claimed.add(match)
            source[k] = match
    else:
        source = {k: k for k in new_keys}

    resolved = []
    for k, _, _ in new_drawn:
        ok = source[k]
        en_val = old_en[ok] if ok is not None else def_en[k]
        zh_val = old_zh[ok] if ok is not None else def_zh[k]
        if en_val != def_en[k]:
            print('kept cards.drawn.%d.%s (en, from %s): "%s", the design says "%s"' % (n, k, ok, en_val, def_en[k]))
        if zh_val != def_zh[k]:
            print('kept cards.drawn.%d.%s (zh-Hans, from %s): "%s", the design says "%s"' % (n, k, ok, zh_val, def_zh[k]))
        resolved.append((k, en_val, zh_val))
    return resolved


def keep_word(old_map, key, default_val, code):
    val = old_map.get(key, default_val)
    if val != default_val:
        print('kept %s (%s): "%s", the design says "%s"' % (key, code, val, default_val))
    return val


def main(folder, only=None, out_dir=None):
    read = lambda name: open(os.path.join(folder, name), encoding='utf-8').read()
    page, css, script = read('built/cards.html'), read('built/cards.css'), read('built/cards.js')
    at = script.index('STYLES = [') + len('STYLES = ')
    styles = json.JSONDecoder().raw_decode(script[at:])[0]
    known = {s['n'] for s in styles}
    if only is not None:
        unknown = sorted(only - known)
        if unknown: sys.exit('unknown style number(s) in --only: ' + ','.join(map(str, unknown)))

    # The style sheet: one part for each style, then the small pictures, then what all of them share.
    box = re.search(r'\.keel \.cd-box\{[^}]*\}\n', css).group(0)
    marks = [(m.start(), int(m.group(1))) for m in re.finditer(r'/\* style (\d+): [A-Z][^*]*\*/', css[:css.index('.keel .cd-t%d{' % styles[0]['n'])])]
    if [n for _, n in marks] != [s['n'] for s in styles]: sys.exit('the styles stand in another order in cards.css')
    marks.append((css.index('.keel .cd-t%d{' % styles[0]['n']), 0))
    own = {n: css[a:b] for (a, n), (b, _) in zip(marks, marks[1:])}
    hold = css[css.index('/* hold:'):css.index('.keel .cd-box .cd-%d .hold{' % styles[0]['n'])]
    edges = css[css.index('.keel .cd-box .cd-%d .hold{' % styles[0]['n']):css.index('.keel .cd-box .cd-r{')]
    shared_start = css.index('.keel .cd-box .cd-r{')
    panel_mark = '/* the panel of the system'
    shared = css[shared_start:css.index(panel_mark)] if panel_mark in css else css[shared_start:]

    old_files = {code: open(STRINGS % code, encoding='utf-8').read() for code in ('en', 'zh-Hans')}
    old_entries = {code: parse_block(old_files[code]) for code in ('en', 'zh-Hans')}
    old_maps = {code: dict(old_entries[code]) for code in ('en', 'zh-Hans')}

    dest = (out_dir.rstrip('/') + '/') if out_dir else OUT
    os.makedirs(dest, exist_ok=True)
    selected = [s for s in styles if only is None or s['n'] in only]
    by_style = {}  # n -> {'en': [(key, val), ...], 'zh-Hans': [(key, val), ...]}
    total_words = 0

    for s in selected:
        n = s['n']
        start = page.index('<sc-if value="{{cards.c.s%d}}"' % n)
        card = page[start:end_of(page, start)]
        card = re.sub(r'^<sc-if[^>]*>|</sc-if>$', '', card)
        card = re.sub(r' on[A-Z]\w+="[^"]*"| hint-placeholder-[a-z]+="[^"]*"', '', card)
        texts = {}
        # A word inside an SVG text stands there twice, each with the size of its language: both ask for the same word.
        # Matches cards.zh/cards.en as well as flat/non-flat pairs cards.zhW/cards.enW and cards.zhF/cards.enF.
        pair = re.compile(
            r'<sc-if value="\{\{cards\.zh([WF]?)\}\}">((?:(?!</sc-if>).)*)</sc-if>\s*'
            r'<sc-if value="\{\{cards\.en\1\}\}">((?:(?!</sc-if>).)*)</sc-if>',
            re.S,
        )
        def once(m):
            suffix = m.group(1)
            groups = (m.group(2), m.group(3))
            word = [re.search(r'>([^<>]+)</text', x.replace('</textPath>', '')) for x in groups]
            chinese, english = (html.unescape(w.group(1)) for w in word)
            key = next((k for k, v in texts.items() if v == (english, chinese)), 't%d' % len(texts))
            texts[key] = (english, chinese)
            out = [x.replace('>' + w.group(1) + '<', '>{{cards.x.%s}}<' % key, 1) for x, w in zip(groups, word)]
            return '<sc-if value="{{cards.zh%s}}">%s</sc-if><sc-if value="{{cards.en%s}}">%s</sc-if>' % (suffix, out[0], suffix, out[1])
        card = pair.sub(once, card)
        sizes = {k: v[2:] for k, v in s['x'].items()}
        texts.update({k: (v[1], v[0]) for k, v in s['x'].items()})

        en_rows, zh_rows = [], []
        for i, side in enumerate(('gain', 'loss')):
            if s['words'][i][1]:
                key = 'cards.words.%d.%s' % (n, side)
                en_def = quoted(CORRECTED.get(s['words'][i][1], s['words'][i][1]))
                zh_def = quoted(CORRECTED.get(s['words'][i][0], s['words'][i][0]))
                en_rows.append((key, keep_word(old_maps['en'], key, en_def, 'en')))
                zh_rows.append((key, keep_word(old_maps['zh-Hans'], key, zh_def, 'zh-Hans')))

        prefix = 'cards.drawn.%d.' % n
        old_drawn_en = [(k[len(prefix):], v) for k, v in old_entries['en'] if k.startswith(prefix)]
        old_drawn_zh = [(k[len(prefix):], v) for k, v in old_entries['zh-Hans'] if k.startswith(prefix)]
        new_drawn = [(k, texts[k][0], texts[k][1]) for k in texts]
        for k, en_val, zh_val in resolve_drawn(n, new_drawn, old_drawn_en, old_drawn_zh):
            en_rows.append((prefix + k, en_val))
            zh_rows.append((prefix + k, zh_val))

        by_style[n] = {'en': en_rows, 'zh-Hans': zh_rows}
        total_words += len(en_rows)

        for k in texts: sizes.setdefault(k, ['', ''])
        style = {'n': n, 'calm': bool(s.get('calm')), 'x': sizes, 'm': s['m']}
        edge = '\n'.join(l for l in edges.split('\n') if '.cd-%d ' % n in l or '.qc%d-' % n in l)
        rules = '\n'.join(l for l in shared.split('\n') if not (q := set(re.findall(r'\.qc(\d+)-', l))) or str(n) in q)
        text = PAGE % {'policy': POLICY, 'name': s['name'], 'n': n, 'card': card, 'style': json.dumps(style),
                       'css': '\n'.join((box, own[n], hold, edge, rules, REPAIRS.get(n, '')))}
        text = as_seen(text)
        if OTHER.search(html.unescape(text)): sys.exit('style %d: Chinese is left in the page' % n)
        if re.search(r'https?:|url\((?!#|data:)|@import|javascript:', text): sys.exit('style %d: the page names an address' % n)
        open(dest + 's%d.html' % n, 'w', encoding='utf-8').write(text)
        for source, target in (('%d.jpg' % n, 't%d-zh.jpg' % n), ('en-%d.jpg' % n, 't%d-en.jpg' % n)):
            shutil.copyfile(os.path.join(folder, 'thumbs', source), dest + target)

    for code in ('en', 'zh-Hans'):
        old = old_files[code]
        if only is None:
            merged = [pair for s in styles for pair in by_style[s['n']][code]]
        else:
            # Replace only the named styles' lines in-place, preserving every other style's words and exact block order.
            merged = []
            placed = set()
            for key, val in old_entries[code]:
                sn = style_of_key(key)
                if sn in by_style:
                    if sn not in placed:
                        merged.extend(by_style[sn][code])
                        placed.add(sn)
                else:
                    merged.append((key, val))
            for s in selected:
                if s['n'] not in placed and by_style[s['n']][code]:
                    merged.extend(by_style[s['n']][code])
                    placed.add(s['n'])
        block = '\n'.join([FIRST] + ['"%s" = "%s";' % pair for pair in merged] + [LAST])
        if FIRST in old: new = old[:old.index(FIRST)] + block + old[old.index(LAST) + len(LAST):]
        else: new = old.rstrip('\n') + '\n\n' + block + '\n'
        target = os.path.join(dest, '%s.strings' % code) if out_dir else (STRINGS % code)
        if out_dir or new != old:
            open(target, 'w', encoding='utf-8').write(new)
    print('%d styles, %d words' % (len(selected), total_words))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Build result card pages and thumbnails from the prototype output.')
    parser.add_argument('folder', help='Design output folder containing built/ and thumbs/.')
    # --only stays available for rebuilding individual styles during future design iterations.
    parser.add_argument('--only', help='Comma-separated style numbers to build (e.g. 1,4,9,13,19,23,24,28,29).')
    parser.add_argument('--out', help='Write outputs and language-file copies into this scratch folder instead of Sources/.')
    args = parser.parse_args()
    only = None
    if args.only is not None:
        parts = [p.strip() for p in args.only.split(',') if p.strip()]
        if not parts or any(not p.isdigit() for p in parts):
            sys.exit('--only expects comma-separated style numbers, e.g. --only 1,4,9')
        only = {int(p) for p in parts}
    main(args.folder, only=only, out_dir=args.out)
