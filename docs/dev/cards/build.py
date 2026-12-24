#!/usr/bin/env python3
"""Makes the pages of the result cards (PLAN.md, A61) out of the approved design: one file for each of the 30 styles.

  python3 docs/dev/cards/build.py <folder of the design>

The folder is the one that make.py of the design leaves behind: built/cards.html, built/cards.css, built/cards.js and thumbs/.
It writes Sources/KeelApp/Resources/Cards/s<n>.html and the small pictures t<n>-en.jpg and t<n>-zh.jpg, and puts the words of the
drawings into both Localizable.strings, between the two lines that name this file. It is run by hand, when the design has changed;
card.js beside the pages is written by hand and stays. No Chinese stands in the pages or here: a page asks Keel for its words.
"""
import html, json, os, re, shutil, sys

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
.keel.still{background:#E9E9EC!important}
.keel.still .cd-box.cd-box{left:9px;top:9px}
.keel.still .cd-box .hold.hold{transform:none!important;box-shadow:var(--in,none)!important;filter:none!important}
.keel.still .hold .h-near{translate:none!important}
.keel.still .qc3-shadow{display:none}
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


def as_seen(text):
    for drawn, seen in SEEN: text = text.replace(drawn, seen)
    left = re.search(r'ui-rounded[^;}]*Arial|tabular-nums', text)
    if left: sys.exit('a font or its figures are written in another way: ' + left.group(0))
    return text


# Measured in the page of the app: a few words of the quiet styles had a little less contrast than 4.5 : 1, and the last line of the
# terminal broke into two when it said PAPER beside a long date. 1 and 5: card.js fills in the name of the company in a span of its own, which
# has to take the size that was worked out for it.
REPAIRS = {
    1: '.qc1-sym>span>span{font-size:inherit}', 5: '.qc5-sym>span>span{font-size:inherit}',
    10: '.keel .qc10-foot{white-space:nowrap;gap:5px}.keel .qc10-foot em{font-size:11px}',
    16: '.keel .qc16-sym em,.keel .qc16-amt em{color:#B9BCC4}', 18: '.keel .qc18-sym em{color:#B4BECF}',
    24: '.keel .qc24-loss{--res:#FFDAD3}.keel .qc24-tg{opacity:.92}', 30: '.keel .qc30-tg{opacity:1}',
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


def kept(old, words):
    """the words with those that stand in the language file already: what was corrected there stays (A103), and is named"""
    there = dict(re.findall(r'^"(cards\.[^"]+)" = "(.*)";$', old, re.M))
    for key, word in words:
        if there.get(key, word) != word: print('kept %s: "%s", the design says "%s"' % (key, there[key], word))
    return [(key, there.get(key, word)) for key, word in words]


def main(folder):
    read = lambda name: open(os.path.join(folder, name), encoding='utf-8').read()
    page, css, script = read('built/cards.html'), read('built/cards.css'), read('built/cards.js')
    at = script.index('STYLES = [') + len('STYLES = ')
    styles = json.JSONDecoder().raw_decode(script[at:])[0]

    # The style sheet: one part for each style, then the small pictures, then what all of them share.
    box = re.search(r'\.keel \.cd-box\{[^}]*\}\n', css).group(0)
    marks = [(m.start(), int(m.group(1))) for m in re.finditer(r'/\* style (\d+): [A-Z][^*]*\*/', css[:css.index('.keel .cd-t%d{' % styles[0]['n'])])]
    if [n for _, n in marks] != [s['n'] for s in styles]: sys.exit('the styles stand in another order in cards.css')
    marks.append((css.index('.keel .cd-t%d{' % styles[0]['n']), 0))
    own = {n: css[a:b] for (a, n), (b, _) in zip(marks, marks[1:])}
    hold = css[css.index('/* hold:'):css.index('.keel .cd-box .cd-%d .hold{' % styles[0]['n'])]
    edges = css[css.index('.keel .cd-box .cd-%d .hold{' % styles[0]['n']):css.index('.keel .cd-box .cd-r{')]
    shared = css[css.index('.keel .cd-box .cd-r{'):]

    words = []   # key, English, Chinese
    os.makedirs(OUT, exist_ok=True)
    for s in styles:
        n = s['n']
        start = page.index('<sc-if value="{{cards.c.s%d}}"' % n)
        card = page[start:end_of(page, start)]
        card = re.sub(r'^<sc-if[^>]*>|</sc-if>$', '', card)
        card = re.sub(r' on[A-Z]\w+="[^"]*"| hint-placeholder-[a-z]+="[^"]*"', '', card)
        texts = {}
        # A word inside an SVG text stands there twice, each with the size of its language: both ask for the same word.
        pair = re.compile(r'<sc-if value="\{\{cards\.zh\}\}">((?:(?!</sc-if>).)*)</sc-if>\s*<sc-if value="\{\{cards\.en\}\}">((?:(?!</sc-if>).)*)</sc-if>', re.S)
        def once(m):
            word = [re.search(r'>([^<>]+)</text', x.replace('</textPath>', '')) for x in m.groups()]
            chinese, english = (html.unescape(w.group(1)) for w in word)
            key = next((k for k, v in texts.items() if v == (english, chinese)), 't%d' % len(texts))
            texts[key] = (english, chinese)
            out = [x.replace('>' + w.group(1) + '<', '>{{cards.x.%s}}<' % key, 1) for x, w in zip(m.groups(), word)]
            return '<sc-if value="{{cards.zh}}">%s</sc-if><sc-if value="{{cards.en}}">%s</sc-if>' % tuple(out)
        card = pair.sub(once, card)
        sizes = {k: v[2:] for k, v in s['x'].items()}
        texts.update({k: (v[1], v[0]) for k, v in s['x'].items()})
        for i, side in enumerate(('gain', 'loss')):
            if s['words'][i][1]: words.append(('cards.words.%d.%s' % (n, side), s['words'][i][1], s['words'][i][0]))
        words += [('cards.drawn.%d.%s' % (n, k), *texts[k]) for k in texts]
        for k in texts: sizes.setdefault(k, ['', ''])
        style = {'n': n, 'calm': bool(s.get('calm')), 'x': sizes, 'm': s['m']}
        edge = '\n'.join(l for l in edges.split('\n') if '.cd-%d ' % n in l or '.qc%d-' % n in l)
        rules = '\n'.join(l for l in shared.split('\n') if not (q := set(re.findall(r'\.qc(\d+)-', l))) or str(n) in q)
        text = PAGE % {'policy': POLICY, 'name': s['name'], 'n': n, 'card': card, 'style': json.dumps(style),
                       'css': '\n'.join((box, own[n], hold, edge, rules, REPAIRS.get(n, '')))}
        text = as_seen(text)
        if OTHER.search(html.unescape(text)): sys.exit('style %d: Chinese is left in the page' % n)
        if re.search(r'https?:|url\((?!#|data:)|@import|javascript:', text): sys.exit('style %d: the page names an address' % n)
        open(OUT + 's%d.html' % n, 'w', encoding='utf-8').write(text)
        for source, target in (('%d.jpg' % n, 't%d-zh.jpg' % n), ('en-%d.jpg' % n, 't%d-en.jpg' % n)):
            shutil.copyfile(os.path.join(folder, 'thumbs', source), OUT + target)

    for place, code in ((1, 'en'), (2, 'zh-Hans')):
        path = STRINGS % code
        old = open(path, encoding='utf-8').read()
        drawn = [(w[0], quoted(CORRECTED.get(w[place], w[place]))) for w in words]
        block = '\n'.join([FIRST] + ['"%s" = "%s";' % pair for pair in kept(old, drawn)] + [LAST])
        if FIRST in old: new = old[:old.index(FIRST)] + block + old[old.index(LAST) + len(LAST):]
        else: new = old.rstrip('\n') + '\n\n' + block + '\n'
        open(path, 'w', encoding='utf-8').write(new)
    print('%d styles, %d words' % (len(styles), len(words)))


if __name__ == '__main__':
    if len(sys.argv) != 2: sys.exit(__doc__)
    main(sys.argv[1])
