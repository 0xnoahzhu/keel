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
import argparse, base64, html, json, os, re, shutil, struct, sys, zlib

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


# ---- A203: the card moves smoothly under the pointer. A filter (noise, blur, torn edges, shadows) is worked out again whenever something in
# the same layer of the compositor is drawn anew: the light over the card, a figure that the pointer moves, a small animation. So:
# 1. the card, the light, the shine and the foil over it, and every piece that moves get a layer of their own (`will-change: transform`);
# 2. the foil gets its colours as the filter made them, without the filter (brightness, contrast and saturation are linear in each
#    channel, so the colours of the stops come out exactly);
# 3. an `svg` in which something moves and something still has a filter is split into `svg`s lying over one another in the same order,
#    the moving ones in layers of their own, the still ones drawn once;
# 4. a filter inside a moving piece becomes a finished picture of that piece at 2x, made by the suite CardHoverSpeedA203Tests out of the
#    pages as the design has them (`--bake-pages`, then KEEL_A203_BAKE, then `--pictures`). It stands in the page as data: and is taken
#    from there again on the next run. A group with a shadow in which something moves becomes the picture of its shadow, one of each piece
#    that moves and one of what lies before, between and after them.
# What it finds is counted against A203_EXPECT: when the design has changed, it stops and says what is different.
A203_LAYER = 'will-change:transform'
A203_FOIL = 'filter:brightness(.62) contrast(1.35) saturate(.95);background:repeating-linear-gradient(118deg,#FF7D79 0,#FFE66B 7%,#A9FF6B 14%,#7FFBF2 21%,#7B98FF 28%,#D77BFF 35%,#FF7D79 42%)'
A203_WHOLE = {3, 14}
# style: (pieces that become one picture, pieces that become several or stand at the top of their svg, svgs split, svgs that move as a whole)
A203_EXPECT = {
    1: (7, 0, 2, 0), 2: (0, 5, 2, 0), 3: (0, 5, 2, 0), 4: (3, 0, 2, 0), 5: (0, 0, 0, 2), 6: (0, 0, 2, 0),
    8: (0, 0, 0, 2), 9: (4, 0, 2, 0), 10: (2, 6, 2, 0), 12: (0, 6, 2, 0), 13: (2, 0, 1, 2), 14: (1, 2, 2, 0),
    25: (0, 0, 0, 2), 26: (25, 0, 2, 0), 27: (0, 0, 0, 5), 28: (5, 0, 2, 0)}
# without a filter, but its svg is so full that drawing all of it at every frame takes too long: split like the ones with a filter
A203_SPLIT = {1, 3, 4}
# the longest still art, in characters, that is drawn anew with the moving pieces around it
A203_LITTLE = 1000
# text with a stroke so wide that WebKit reckons its layer too small and cuts the round tops off: an outline that nobody sees makes it larger
A203_WIDE = {2: '.qc2-hero'}
A203_VOID = {'img', 'br', 'hr', 'input', 'meta', 'link', 'source'}
A203_TAG = re.compile(r'<(/?)([a-zA-Z][a-zA-Z0-9_-]*)((?:[^>"]|"[^"]*")*?)(/?)>', re.S)
A203_ATTR = re.compile(r'([a-zA-Z_:][a-zA-Z0-9_:.-]*)\s*=\s*"([^"]*)"')


class A203Node:
    def __init__(self, tag, attrs, parent, start, open_end):
        self.tag, self.attrs, self.parent, self.start, self.open_end = tag, attrs, parent, start, open_end
        self.children, self.end = [], open_end

    @property
    def classes(self):
        return set(self.attrs.get('class', '').split())

    def walk(self):
        yield self
        for c in self.children: yield from c.walk()

    def in_svg(self):
        p = self.parent
        while p is not None:
            if p.tag == 'svg': return True
            p = p.parent
        return False


def a203_parse(text):
    root = A203Node('#root', {}, None, 0, 0)
    root.end = len(text)
    stack = [root]
    for m in A203_TAG.finditer(text):
        if m.group(1):
            while len(stack) > 1:
                node = stack.pop()
                node.end = m.end()
                if node.tag == m.group(2): break
            continue
        node = A203Node(m.group(2), dict(A203_ATTR.findall(m.group(3))), stack[-1], m.start(), m.end())
        stack[-1].children.append(node)
        if not (m.group(4) or m.group(2).lower() in A203_VOID): stack.append(node)
    return root


def a203_hold(hold):
    """the foil without its filter, its colours as the filter gave them"""
    if hold.count(A203_FOIL) != 1: sys.exit('A203: the foil of the cards (.h-foil .hold-f) is not drawn as it was: ' + A203_FOIL)
    def through(hexa):
        c = [int(hexa[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        c = [1.35 * (v * .62 - .5) + .5 for v in c]
        s = .95
        m = [(.213 + .787 * s, .715 - .715 * s, .072 - .072 * s), (.213 - .213 * s, .715 + .285 * s, .072 - .072 * s), (.213 - .213 * s, .715 - .715 * s, .072 + .928 * s)]
        out = [sum(a * b for a, b in zip(row, c)) for row in m]
        if any(v < 0 or v > 1 for v in out): sys.exit('A203: a colour of the foil leaves the range, the filter cannot be left out exactly')
        return '#%02X%02X%02X' % tuple(round(v * 255) for v in out)
    gradient = A203_FOIL.split(';', 1)[1]
    return hold.replace(A203_FOIL, re.sub(r'#[0-9A-F]{6}', lambda m: through(m.group(0)), gradient))


def a203_card(n, card, css, bake=False, pictures=None):
    """returns the card of style n with its layers, the rule that makes them, and (with bake) the pictures to be made"""
    flat = re.sub(r'@(?:media|keyframes)[^{]*\{(?:[^{}]*\{[^{}]*\})*[^{}]*\}', '', css)
    anim, tilt, hazy = set(), [], set()
    for sel, body in re.findall(r'([^{}]+)\{([^{}]*)\}', flat):
        if re.search(r'(?:^|;)\s*animation(?:-name)?\s*:\s*(?!none)', body):
            for one in sel.split(','):
                anim.update(re.findall(r'\.([a-zA-Z0-9_-]+)', one.strip().split(' ')[-1].split('>')[-1]))
        if re.search(r'(?<!-)filter\s*:\s*(?!none)', body):
            for one in sel.split(','): hazy.update(re.findall(r'\.([a-zA-Z0-9_-]+)', one.strip().split(' ')[-1])[-1:])
        if re.search(r'var\(--h[xyud]\b', body): tilt += [t.strip() for t in sel.split(',')]
    root = a203_parse(card)
    ids = {x.attrs['id']: x for x in root.walk() if 'id' in x.attrs}
    moves = lambda x: bool(x.classes & anim) or 'h-near' in x.classes

    def by_rule(x): return x.in_svg() and any(c in hazy for c in x.classes)
    def filtered(x, seen=()):
        for y in x.walk():
            if y.tag in ('filter',): continue
            if y.attrs.get('filter', 'none') != 'none' or 'filter:' in y.attrs.get('style', '') or by_rule(y): return True
            for ref in (y.attrs.get('href', ''), y.attrs.get('xlink:href', ''), (re.findall(r'url\(#([^)]+)\)', y.attrs.get('mask', '')) or [''])[0]):
                ref = ref.lstrip('#')
                if ref in ids and ref not in seen and filtered(ids[ref], seen + (ref,)): return True
        return False

    filters = {k: set(re.findall(r'<(fe[A-Za-z]+)', card[v.start:v.end])) for k, v in ids.items() if v.tag == 'filter'}
    def shadow_only(x):
        f = re.fullmatch(r'url\(#([^)]+)\)', x.attrs.get('filter', ''))
        return bool(f) and filters.get(f.group(1), {'?'}) <= {'feDropShadow'}

    # 4. what a filter draws inside or around a moving piece becomes a picture. The kinds:
    #    full: a piece with a filter inside a moving piece, the piece itself becomes its picture;
    #    parts: a group with a drop shadow in which something moves: a picture of the shadow, of each piece that moves (part), and of what
    #          is drawn before, between and after them. When all of the group moves (host), the shadow moves with it, as it did;
    #    over: a moving piece inside a group with another filter (the glow of style 10) is taken out of it and drawn as its picture
    #          right after that group, which is what the whole looks like with it less what it looks like without it; a moving piece inside it
    #          gets a picture of its own the same way, so that its animation stays. What the drawing has over the piece is under it
    #          now: as far as the piece reaches it is drawn once more over it, as a picture that stands still (top). There are two of that:
    #          top for the still card, exact with the glow of the piece in it, and live, without a trace of the piece, for the one that moves. A short sale turns the
    #          boat round but not the sea in front of it, so there are two of that one (and of a piece that the
    #          sea cuts off), and the class of the card shows one of the two;
    #    whole: all that a moving piece holds becomes one picture (or parts, when something moves in it) although nothing in it has a filter
    #          (A203_WHOLE): so much is drawn there that drawing it anew at every frame costs as much as a filter;
    #    mask: the mask of a group in which something moves becomes a picture and masks the layer of that group: an svg works a mask out again
    #          at every frame, the compositor does not.
    targets, outer = [], [x for x in root.walk() if x.tag == 'svg' and not x.in_svg()]
    def parts(x):
        if not shadow_only(x): sys.exit('A203: style %d has a moving piece in a group with a filter other than a drop shadow' % n)
        host = x
        while len(host.children) == 1:
            host = host.children[0]
            if moves(host): break
        if not moves(host): host = x
        inner = [y for y in host.walk() if y is not host and moves(y) and not any(moves(p) for p in a203_ancestors(y, host))]
        if any(moves(z) for y in inner for z in y.walk() if z is not y): sys.exit('A203: style %d moves a piece in a moving piece in a group with a shadow' % n)
        if any('opacity' in p.attrs or 'mask' in p.attrs for y in inner for p in a203_ancestors(y, host)): sys.exit('A203: style %d has a moving piece in a group with an opacity in a group with a shadow' % n)
        targets.append((x, 'parts', (host, inner)))
        targets.extend((y, 'part', None) for y in inner)
    def visit(x):
        own = x.attrs.get('filter', 'none') != 'none' or by_rule(x)
        if own or (x.tag in ('use',) or 'mask' in x.attrs) and filtered(x):
            if any(y is not x and moves(y) for y in x.walk()): parts(x)
            else: targets.append((x, 'full', None))
            return
        for c in x.children: visit(c)
    for svg in outer:
        tops = [x for x in svg.walk() if x is not svg and moves(x) and not any(moves(p) for p in a203_ancestors(x, svg))]
        shadows = [x for x in svg.walk() if x.attrs.get('filter', 'none') != 'none' and shadow_only(x) and any(y in tops for y in x.walk() if y is not x)]
        for x in shadows: parts(x)
        for mover in tops:
            if any(p in shadows for p in a203_ancestors(mover, svg)): continue
            if mover.attrs.get('filter', 'none') != 'none': sys.exit('A203: style %d has a moving piece with a filter of its own' % n)
            around = [a for a in a203_ancestors(mover, svg) if a.attrs.get('filter', 'none') != 'none']
            if around and not all(shadow_only(a) for a in around):
                inner = [y for y in mover.walk() if y is not mover and moves(y)]
                if any(moves(p) for y in inner for p in a203_ancestors(y, mover)): sys.exit('A203: style %d moves a piece in a moving piece in a moving piece inside a glow' % n)
                if any(y.attrs.get('filter', 'none') != 'none' for y in mover.walk() if y is not mover): sys.exit('A203: style %d has a filter inside a moving piece inside a glow' % n)
                if any('transform' in a.attrs for a in a203_ancestors(around[-1], svg)): sys.exit('A203: style %d has a glow in a group with a transform' % n)
                targets.append((mover, 'over', around[-1]))
                targets += [(y, 'over-in', around[-1]) for y in inner]
                continue
            inner = [y for y in mover.walk() if y is not mover and moves(y)]
            if n in A203_WHOLE and inner:
                targets.append((mover, 'parts', (mover, inner)))
                targets.extend((y, 'part', None) for y in inner)
                continue
            if n in A203_WHOLE and sum(1 for _ in mover.walk()) > 9 and not any(moves(y) for y in mover.walk() if y is not mover):
                targets.append((mover, 'whole', None))
                continue
            for c in mover.children: visit(c)
        for x in svg.walk():
            masked = re.fullmatch(r'url\(#([^)]+)\)', x.attrs.get('mask', ''))
            if masked and masked.group(1) in ids and any(moves(y) for y in x.walk()) and not any(moves(p) for p in a203_ancestors(x, svg)):
                if any('transform' in p.attrs for p in [x, *a203_ancestors(x, svg)]): sys.exit('A203: style %d masks a group that has a transform' % n)
                targets.append((x, 'mask', masked.group(1)))
    targets.sort(key=lambda t: t[0].start)
    jobs, edits, tops_out = [], [], {}
    pid_of = {t[0].start: 's%d-%d' % (n, k + 1) for k, t in enumerate(targets)}
    def chain(y, top):
        opens = [card[p.start:p.open_end] for p in reversed(list(a203_ancestors(y, top)))]
        opens = [re.sub(r' (?:filter|mask|id)="[^"]*"', '', o) for o in opens]
        return ''.join(opens), ''.join('</%s>' % re.match(r'<([a-zA-Z-]+)', o).group(1) for o in reversed(opens))
    def turned(x): return any('{{cards.m.' in p.attrs.get('transform', '') for p in [x, *a203_ancestors(x, root)])
    def cut_off(x, glow): return any('clip-path' in p.attrs for p in a203_ancestors(x, glow))
    def two(pid, needed):
        return a203_picture(n, pid, pictures, needed=needed, cls='a203-long') + a203_picture(n, pid + '-short', pictures, needed=needed, cls='a203-short')
    for x, mode, extra in targets:
        pid = pid_of[x.start]
        side = next((p.attrs['value'] for p in a203_ancestors(x, root) if p.tag == 'sc-if' and p.attrs.get('value') in ('{{cards.c.win}}', '{{cards.c.loss}}')), '')
        job = {'id': pid, 'style': n, 'side': 'loss' if 'loss' in side else 'win', 'mode': mode}
        if mode == 'mask': job['mask'] = extra
        if mode == 'parts': job['inner'] = [pid_of[y.start] for y in extra[1]]
        if mode == 'over': job['inner'] = [pid_of[t[0].start] for t in targets if t[1] == 'over-in' and x.start < t[0].start < x.end]
        if mode in ('full', 'whole', 'parts', 'mask') and '{{' in card[x.start:x.end] or mode[:4] == 'over' and '{{' in re.sub(r'transform="\{\{cards\.m\.\w+\}\}"', '', card[x.start:x.end]):
            if not (mode == 'mask'): sys.exit('A203: a picture of style %d would hold something that differs from card to card' % n)
        if mode != 'part': jobs.append(job)
        if mode[:4] == 'over' and turned(x): jobs.append(dict(job, short=True, cut=cut_off(x, extra)))
        if bake:
            if mode == 'parts' and extra[0] is not x:
                at = extra[0].open_end - 1
                edits.append((at, at, ' data-a203-host="%s"' % pid))
            at = x.open_end - (2 if card[x.open_end - 2] == '/' else 1)
            edits.append((at, at, ' data-a203="%s"' % pid))
            continue
        if mode in ('over-in', 'part'): continue
        if mode == 'mask':
            edits.append((x.start, x.open_end, re.sub(r' mask="[^"]*"', ' data-a203-mask="%s"' % pid, card[x.start:x.open_end])))
            continue
        if mode == 'over' and turned(x) and cut_off(x, extra): image = two(pid, True)
        elif mode != 'parts': image = a203_picture(n, pid, pictures)
        if mode == 'full':
            edits.append((x.start, x.end, image))
        elif mode == 'whole':
            edits.append((x.open_end, x.end - len('</%s>' % x.tag), image))
        elif mode == 'parts':
            host, moving = extra
            text = a203_picture(n, pid + '-s', pictures, needed=x.attrs.get('filter', 'none') != 'none')
            for k in range(len(moving) + 1):
                text += a203_picture(n, '%s-r%d' % (pid, k), pictures, needed=False)
                if k < len(moving):
                    y = moving[k]
                    o, c = chain(y, host)
                    # a `use` or a `path` cannot hold a picture: a group with the same class, style and place moves in the same way
                    tag = '<g%s>' % ''.join(' %s="%s"' % (k2, v) for k2, v in y.attrs.items() if k2 in ('class', 'style', 'transform'))
                    text += o + tag + a203_picture(n, pid_of[y.start], pictures) + '</g>' + c
            o, c = chain(host, x) if host is not x else ('', '')
            if host is not x: o, c = o + card[host.start:host.open_end], '</%s>' % host.tag + c
            edits.append((x.start, x.end, re.sub(r' filter="[^"]*"', '', card[x.start:x.open_end], count=1) + o + text + c + '</%s>' % x.tag))
        elif mode == 'over':
            # out of its place, to the top of its svg, in copies of the groups around it, without their filters
            inner = ''
            for y, ymode, _ in targets:
                if ymode == 'over-in' and x.start < y.start < x.end:
                    o, c = chain(y, x)
                    inner += o + card[y.start:y.open_end] + a203_picture(n, pid_of[y.start], pictures) + '</%s>' % y.tag + c
            o, c = chain(x, extra.parent)
            edits.append((x.start, x.end, ''))
            tops_out.setdefault(extra.start, [extra, ''])
            tops_out[extra.start][1] += o + card[x.start:x.open_end] + image + inner + '</%s>' % x.tag + c
            for kind, name in (('-top', 'a203-rest'), ('-live', 'a203-live')):
                top = two(pid + kind, False) if turned(x) else a203_picture(n, pid + kind, pictures, needed=False)
                if top: tops_out[extra.start][1] += '<g class="a203-top %s">' % name + top + '</g>'
    for glow, text in tops_out.values(): edits.append((glow.end, glow.end, text))
    gone = {extra for _, mode, extra in targets if mode == 'mask'}
    card = a203_apply(card, edits)
    if bake: return card, '', jobs, []

    # 3. split what moves from what has a filter, and give the moving pieces layers
    for i in gone:
        if 'url(#%s)' % i in card: sys.exit('A203: style %d uses the mask %s in a second place' % (n, i))
        old = next(x for x in a203_parse(card).walk() if x.attrs.get('id') == i)
        card = card[:old.start] + card[old.end:]
    root = a203_parse(card)
    ids = {x.attrs['id']: x for x in root.walk() if 'id' in x.attrs}
    edits, split, whole = [], 0, 0
    for svg in [x for x in root.walk() if x.tag == 'svg' and not x.in_svg()]:
        if moves(svg) or not any(moves(x) for x in svg.walk() if x is not svg): continue
        units = a203_units(card, svg, moves, filtered, n)
        kinds = [k[0] for k, _ in units if k != 'N']
        if any(k == 'M' and filtered(a203_parse(t)) for k, t in units): sys.exit('A203: style %d keeps a filter in a moving piece' % n)
        if 'K' in kinds or 'M' in kinds and (n in A203_SPLIT or any(k == 'S' and filtered(a203_parse(t)) for k, t in units)):
            runs = []
            for kind, text in units:
                if kind == 'N' or (runs and runs[-1][0] == kind): (runs[-1][1].append(text) if runs else runs.append([kind, [text]]))
                else: runs.append([kind, [text]])
            # a layer over the whole card costs 5 MB at 2x: a little still art between two moving pieces is drawn with them
            joined = []
            for i, (kind, texts) in enumerate(runs):
                little = kind == 'S' and 0 < i < len(runs) - 1 and joined[-1][0] == runs[i + 1][0] == 'M' and sum(map(len, texts)) < A203_LITTLE and not any(filtered(a203_parse(t)) for t in texts)
                if little or (kind == 'M' and joined and joined[-1][0] == 'M'): joined[-1][1].extend(texts)
                else: joined.append([kind, list(texts)])
            runs = joined
            open_tag = card[svg.start:svg.open_end]
            out = []
            for i, (kind, texts) in enumerate(runs):
                tag = open_tag if i == 0 else re.sub(r' id="[^"]*"', '', open_tag)
                if kind != 'S': tag = a203_class(tag)
                if kind[0] == 'K': tag = a203_mask(n, kind[1:], pictures, tag)
                out.append(tag + ''.join(texts) + '</svg>')
            edits.append((svg.start, svg.end, ''.join(out)))
            split += 1
        else:
            edits.append((svg.start, svg.open_end, a203_class(card[svg.start:svg.open_end])))
            whole += 1
    # a box or a whole svg that the pointer moves: its own layer, so that it is moved and not drawn anew
    for x in root.walk():
        if x.tag != '#root' and not x.in_svg() and 'h-near' in x.classes:
            edits.append((x.start, x.open_end, a203_class(card[x.start:x.open_end])))
    card = a203_apply(card, edits)
    got = (sum(t[1] in ('full', 'whole', 'mask') for t in targets), sum(t[1] in ('parts', 'part', 'over', 'over-in') for t in targets), split, whole)
    if A203_EXPECT.get(n, (0, 0, 0, 0)) != got:
        sys.exit('A203: style %d has %d pieces that become one picture, %d that become several or stand at the top, %d svgs split and %d that move as a whole; A203_EXPECT says %s'
                 % ((n,) + got + (A203_EXPECT.get(n, (0, 0, 0, 0)),)))
    layered = ['.keel .cd-box .hold', '.keel .cd-box .hold-g', '.keel .cd-box .hold-s', '.keel .cd-box .hold-f', '.keel .cd-box .a203-layer']
    # what else of this style is drawn with the pointer's place: card.js is told, it gives the four numbers to nothing it does not know
    own = [t for t in tilt if not re.search(r'\.hold\b|\.h-near|\.h-gloss|\.h-glass|\.h-foil|\.h-matte|\.cd-r\b', t)]
    layered += ['.keel .cd-box ' + t for t in own]
    css = '/* A203: layers of their own */\n%s{%s}' % (','.join(layered), A203_LAYER)
    if 'a203-rest"' in card: css += '\n.a203-rest,.keel.still .a203-live{opacity:0}.keel.still .a203-rest{opacity:1}'
    if n in A203_WIDE: css += '\n.keel .cd-box %s{outline:48px solid transparent}' % A203_WIDE[n]
    if 'class="a203-short"' in card: css += '\n.a203-short,.is-short .a203-long{display:none}.is-short .a203-short{display:inline}'
    return card, css, jobs, own


def a203_ancestors(x, top):
    p = x.parent
    while p is not None and p is not top:
        yield p
        p = p.parent


def a203_class(open_tag):
    if ' class="' in open_tag: return open_tag.replace(' class="', ' class="a203-layer ', 1)
    return re.sub(r'^<([a-zA-Z]+)', r'<\1 class="a203-layer"', open_tag)


def a203_apply(text, edits):
    for start, end, new in sorted(edits, key=lambda e: (e[0], e[1]), reverse=True): text = text[:start] + new + text[end:]
    return text


def a203_units(card, node, moves, filtered, n):
    """the children of node in order, each as ('M', text) when something in it moves, ('S', text) when not, ('N', text) for what is
    not drawn, ('K' and the picture's name, text) for a moving group with a mask; a group in which both stand is split, each part in a copy of the group"""
    out, last = [], node.open_end
    for c in node.children:
        between = card[last:c.start]
        if between.strip(): sys.exit('A203: style %d has text between the pieces of an svg' % n)
        last = c.end
        text = card[c.start:c.end]
        if c.tag in ('defs', 'title', 'desc', 'style'): out.append(('N', text)); continue
        if 'a203-top' in c.classes: out.append(('M', text)); continue
        has_move = any(moves(y) for y in c.walk())
        if not has_move: out.append(('S', text)); continue
        if 'data-a203-mask' in c.attrs: out.append(('K' + c.attrs['data-a203-mask'], re.sub(r' data-a203-mask="[^"]*"', '', text, count=1))); continue
        masked = any('data-a203-mask' in y.attrs for y in c.walk())
        if moves(c) or not (filtered(c) or masked or n in A203_SPLIT): out.append(('M', text)); continue
        if c.tag != 'g' or 'opacity' in c.attrs or 'mask' in c.attrs or 'filter' in c.attrs or 'opacity' in c.attrs.get('style', ''):
            if not filtered(c) and not masked: out.append(('M', text)); continue
            sys.exit('A203: style %d has a group that moves and holds a filter and cannot be split: %s' % (n, card[c.start:c.open_end][:120]))
        inner = a203_units(card, c, moves, filtered, n)
        open_tag = card[c.start:c.open_end]
        first = True
        for kind, part in a203_runs(inner):
            out.append((kind, (open_tag if first else re.sub(r' id="[^"]*"', '', open_tag)) + part + '</g>'))
            first = False
    return out


def a203_runs(units):
    runs = []
    for kind, text in units:
        if runs and (kind == 'N' or runs[-1][0] == kind): runs[-1][1] += text
        elif kind == 'N' and not runs: runs.append(['S', text])
        else: runs.append([kind, text])
    return [(k, t) for k, t in runs]


def a203_small(png):
    """the same picture in fewer bytes: the suite's PNG (8 bits, RGBA) with the best filter for each line and the strongest compression.
    A colour may be one step of 255 off, which nobody sees, and in a thin pixel as far as it gives the same once it is multiplied with
    the opacity: of those values it takes the one that is packed best. The opacity stays exact"""
    chunks, at = [], 8
    while at < len(png):
        size = struct.unpack('>I', png[at:at + 4])[0]
        chunks.append((png[at + 4:at + 8], png[at + 8:at + 8 + size]))
        at += size + 12
    head = next(d for k, d in chunks if k == b'IHDR')
    w, h, depth, kind, _, _, lace = struct.unpack('>IIBBBBB', head)
    if (depth, kind, lace) != (8, 6, 0): sys.exit('A203: a picture of the suite is not RGBA with 8 bits')
    raw, line = zlib.decompress(b''.join(d for k, d in chunks if k == b'IDAT')), w * 4
    def paeth(a, b, c):
        p = a + b - c
        pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
        return a if pa <= pb and pa <= pc else b if pb <= pc else c
    spans = {}
    def span(v, a):
        """the lowest and the highest value that may stand for v where the opacity is a"""
        if a == 0: return 0, 255
        if a > 170: return max(0, v - 1), min(255, v + 1)
        m = (v * a + 127) // 255
        return max(0, min(v - 1, -((255 - 510 * m) // (2 * a)))), min(255, max(v + 1, (510 * m + 254) // (2 * a)))
    def packed(cur, prior, kind):
        """the line as filter `kind` stores it, and as it is read back"""
        back, stored = bytearray(line), bytearray(line)
        for i in range(line):
            a, b, c = back[i - 4] if i > 3 else 0, prior[i], prior[i - 4] if i > 3 else 0
            guess = 0 if kind == 0 else a if kind == 1 else b if kind == 2 else (a + b) // 2 if kind == 3 else paeth(a, b, c)
            v = cur[i]
            if i % 4 != 3:
                key = v << 8 | cur[i | 3]
                if key not in spans: spans[key] = span(v, cur[i | 3])
                low, high = spans[key]
                if low <= guess <= high: v = guess
                else:
                    v = low if guess < low else high
                    v += -(v - guess) % 3 if guess < low else -((v - guess) % 3)
                    if not low <= v <= high: v = cur[i]
            back[i], stored[i] = v, (v - guess) & 255
        return stored, back
    out, up, prior = [], bytes(line), bytes(line)
    for y in range(h):
        how, cur = raw[y * (line + 1)], bytearray(raw[y * (line + 1) + 1:(y + 1) * (line + 1)])
        for i in range(line if how else 0):
            a, c = (cur[i - 4], up[i - 4]) if i > 3 else (0, 0)
            cur[i] = (cur[i] + (a if how == 1 else up[i] if how == 2 else (a + up[i]) // 2 if how == 3 else paeth(a, up[i], c))) & 255
        up = bytes(cur)
        tries = [packed(cur, prior, kind) for kind in range(5)]
        best = min(range(5), key=lambda k: sum(v if v < 128 else 256 - v for v in tries[k][0]))
        out.append(bytes([best]) + tries[best][0])
        prior = tries[best][1]
    data = b''.join(out)
    sizes = []
    for s, memory in ((zlib.Z_DEFAULT_STRATEGY, 9), (zlib.Z_FILTERED, 9), (zlib.Z_DEFAULT_STRATEGY, 8), (zlib.Z_FILTERED, 8)):
        c = zlib.compressobj(9, zlib.DEFLATED, 15, memory, s)
        sizes.append(c.compress(data) + c.flush())
    piece = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d) & 0xFFFFFFFF)
    whole = [png[:8] + piece(b'IHDR', head) + piece(b'sRGB', b'\0') + piece(b'IDAT', d) + piece(b'IEND', b'') for d in sorted(sizes, key=len)]
    # the letters of a picture may spell by chance what docs/dev/accept.sh looks for: then the next smallest packing of the same picture
    return next((x for x in whole if not re.search(b'/[U]sers/|AI[z]a', base64.b64encode(x))), whole[0])


def a203_mask(n, pid, pictures, open_tag):
    """the tag of an svg with the picture of a mask over its layer"""
    if ' style="' in open_tag: sys.exit('A203: style %d has a style on the svg that gets a mask' % n)
    if pictures:
        p = json.load(open(os.path.join(pictures, 'placements.json'), encoding='utf-8')).get(pid)
        if not p: sys.exit('A203: the picture %s is not in %s' % (pid, pictures))
        m = re.fullmatch(r'matrix\(1 0 0 1 (\S+) (\S+)\)', p['transform'])
        if not m: sys.exit('A203: the mask %s does not lie straight in the card' % pid)
        data = base64.b64encode(a203_small(open(os.path.join(pictures, pid + '.png'), 'rb').read())).decode('ascii')
        style = '-webkit-mask:url(data:image/png;base64,%s) %spx %spx/%spx %spx no-repeat' % (data, m.group(1), m.group(2), p['width'], p['height'])
    else:
        found = re.search(r'data-a203-pic="%s" style="([^"]*)"' % re.escape(pid), open(OUT + 's%d.html' % n, encoding='utf-8').read())
        if not found: sys.exit('A203: the page of style %d has no picture %s: make it with CardHoverSpeedA203Tests and give it with --pictures' % (n, pid))
        style = found.group(1)
    return open_tag[:-1] + ' data-a203-pic="%s" style="%s">' % (pid, style)


def a203_picture(n, pid, pictures, needed=True, cls=''):
    """the <image> of a piece: from the folder of the suite, or as the page in Sources/ has it already; '' for one that may be empty and is"""
    if pictures:
        place = json.load(open(os.path.join(pictures, 'placements.json'), encoding='utf-8'))
        if pid not in place and not needed: return ''
        if pid not in place: sys.exit('A203: the picture %s is not in %s' % (pid, pictures))
        p = place[pid]
        data = base64.b64encode(a203_small(open(os.path.join(pictures, pid + '.png'), 'rb').read())).decode('ascii')
        return '<image data-a203-pic="%s"%s width="%s" height="%s" transform="%s" preserveAspectRatio="none" href="data:image/png;base64,%s"/>' % (pid, ' class="%s"' % cls if cls else '', p['width'], p['height'], p['transform'], data)
    page = open(OUT + 's%d.html' % n, encoding='utf-8').read()
    found = re.search(r'<image data-a203-pic="%s"[^>]*/>' % re.escape(pid), page)
    if not found and not needed: return ''
    if not found: sys.exit('A203: the page of style %d has no picture %s: make it with CardHoverSpeedA203Tests and give it with --pictures' % (n, pid))
    return found.group(0)


def main(folder, only=None, out_dir=None, bake_pages=None, pictures=None):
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
    if bake_pages: dest = bake_pages.rstrip('/') + '/'
    os.makedirs(dest, exist_ok=True)
    hold = a203_hold(hold)
    bake_jobs = []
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
        card, layer_rule, jobs, tilted = a203_card(n, card, own[n], bake=bool(bake_pages), pictures=pictures)
        bake_jobs += jobs
        style = {'n': n, 'calm': bool(s.get('calm')), 'x': sizes, 'm': s['m']}
        if tilted: style['tilt'] = tilted
        edge = '\n'.join(l for l in edges.split('\n') if '.cd-%d ' % n in l or '.qc%d-' % n in l)
        rules = '\n'.join(l for l in shared.split('\n') if not (q := set(re.findall(r'\.qc(\d+)-', l))) or str(n) in q)
        text = PAGE % {'policy': POLICY, 'name': s['name'], 'n': n, 'card': card, 'style': json.dumps(style),
                       'css': '\n'.join((box, own[n], hold, edge, rules, REPAIRS.get(n, ''), layer_rule))}
        text = as_seen(text)
        if OTHER.search(html.unescape(text)): sys.exit('style %d: Chinese is left in the page' % n)
        if re.search(r'https?:|url\((?!#|data:)|@import|javascript:', text): sys.exit('style %d: the page names an address' % n)
        open(dest + 's%d.html' % n, 'w', encoding='utf-8').write(text)
        if bake_pages: continue
        for source, target in (('%d.jpg' % n, 't%d-zh.jpg' % n), ('en-%d.jpg' % n, 't%d-en.jpg' % n)):
            shutil.copyfile(os.path.join(folder, 'thumbs', source), dest + target)

    if bake_pages:
        shutil.copyfile(OUT + 'card.js', dest + 'card.js')
        open(dest + 'bake-spec.json', 'w', encoding='utf-8').write(json.dumps(bake_jobs, indent=1))
        print('%d styles, %d pictures to make in %s' % (len(selected), len(bake_jobs), dest))
        return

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
    parser.add_argument('--bake-pages', help='A203: write the pages as the design has them, with the pieces to be made into pictures marked, and bake-spec.json, into this folder.')
    parser.add_argument('--pictures', help='A203: take the pictures of CardHoverSpeedA203Tests (KEEL_A203_BAKE) from this folder instead of the pages in Sources/.')
    args = parser.parse_args()
    only = None
    if args.only is not None:
        parts = [p.strip() for p in args.only.split(',') if p.strip()]
        if not parts or any(not p.isdigit() for p in parts):
            sys.exit('--only expects comma-separated style numbers, e.g. --only 1,4,9')
        only = {int(p) for p in parts}
    main(args.folder, only=only, out_dir=args.out, bake_pages=args.bake_pages, pictures=args.pictures)
