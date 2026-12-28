#!/usr/bin/env python3
"""Runs the tests of the package as it was built last, in many small parts at the same time.

usage: tests.py all <folder> [--packaging] [--workers 6]   every test once, and every picture; logs and pictures go to <folder>
       tests.py only <regular expression> [--workers 4]    the tests whose name matches, for example 'UsingOrdersTests/' or
                                                           'KeelCoreTests\\.Ticket'; as quick as it gets, prints what fails
Build first (swift build --build-tests ...): this script builds nothing.

`swift test` goes through all test bundles for every call (five seconds even when nothing matches). Here the helper of Apple's
tool chain is started for one bundle directly, so a part costs a fifth of a second and there can be many: the window tests, which
use one core each, share the cores evenly, the longest first. Nothing is left out: the tests are listed first, and a listed test
that did not run counts as a failure. "all --packaging" also builds and signs the finished app; the pictures are then drawn by
that app instead of the bare program.

A test that fails while the computer is busy runs once more, alone, after all others. When it passes then, the run counts as good
and names it as "unsteady": somebody has to look at it. More than three failed tests, a crash and a part that hangs get no second
try."""
import ctypes
import argparse
import collections
import ctypes
import fcntl
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

# Whoever works at this computer goes first at the disk: an app that wants a page of itself back does not wait behind the tests
# (`setiopolicy_np`: disk, process, utility). Everything this script starts inherits it.
ctypes.CDLL(None).setiopolicy_np(0, 0, 4)

ROOT = os.path.realpath(os.environ.get('KEEL_CHECK_FOLDER') or os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.realpath(os.path.join(ROOT, '.build', 'debug'))
SHORT = 200       # seconds of processor time: a list of single tests that takes no longer has places of its own
GOAL = 25        # seconds of processor time that a part should take at most, as far as single tests allow it
LIMIT = 900      # seconds after which a part counts as hanging
PICTURE_PARTS = 4
COLOUR = re.compile(r'\x1b\[[0-9;]*m')
# Suites whose work is done by processes of macOS (WebKit draws the result cards): their processor time says nothing, so each test is a part of its own.
SPLIT = {'CardPageTests'}
# Seconds of processor time that a test of a bundle takes as long as its suite has never been measured. The gateway tests run whole days.
GUESSES = {'KeelAppTests': 1.5, 'KeelGatewayTests': 12, 'KeelIBTests': 0.6}


def capture(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout.strip()


SWIFT = capture('xcrun', '--find', 'swift-build')
HELPER = os.path.join(os.path.dirname(os.path.dirname(SWIFT)), 'libexec', 'swift', 'pm', 'swiftpm-testing-helper')
PLATFORM = os.path.join(capture('xcrun', '--sdk', 'macosx', '--show-sdk-platform-path'), 'Developer')
ENVIRONMENT = dict(os.environ,
                   DYLD_FRAMEWORK_PATH=f'{PLATFORM}/Library/Frameworks:{PLATFORM}/Library/PrivateFrameworks',
                   DYLD_LIBRARY_PATH=f'{BIN}:{PLATFORM}/usr/lib',
                   SWIFT_TESTING_XCTEST_INTEROP_MODE='complete')


def helper(bundle, *arguments):
    program = f'{BIN}/{bundle}.xctest/Contents/MacOS/{bundle}'
    return [HELPER, '--test-bundle-path', program, *arguments, program, '--testing-library', 'swift-testing']


def listed_tests():
    """{(bundle, suite): [test, ...]}; the suite of a test that stands alone is ''."""
    bundles = sorted(d for d in os.listdir(f'{ROOT}/Tests') if os.path.isdir(f'{ROOT}/Tests/{d}') and d.endswith('Tests'))
    runs = {}
    for bundle in bundles:
        if not os.path.exists(f'{BIN}/{bundle}.xctest/Contents/MacOS/{bundle}'):
            sys.exit(f'{bundle} is not built: swift build --build-tests first')
        runs[bundle] = subprocess.Popen(helper(bundle, '--list-tests'), cwd=ROOT, env=ENVIRONMENT, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, text=True)
    suites = collections.OrderedDict()
    for bundle, run in runs.items():
        text = run.communicate()[0]
        if run.returncode != 0:
            sys.exit(f'the tests of {bundle} cannot be listed:\n{text[-1500:]}')
        for line in text.splitlines():
            if not line.startswith(bundle + '.'):
                continue
            suite, _, test = line[len(bundle) + 1:].rpartition('/')
            suites.setdefault((bundle, suite), []).append(test)
    return suites


def escaped(text):
    return re.sub(r'([.()\[\]{}*+?^$|\\])', r'\\\1', text)


def end(process):
    """Ends a part and what it started. macOS refuses it with "not permitted" when the part has ended and only waits to be asked for its result."""
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


class Part:
    def __init__(self, name, cost, tests=None, command=None, weight=1):
        self.name, self.cost, self.weight = name, cost, weight
        self.tests = tests or {}      # {(bundle, suite): [test, ...]}
        self.command = command
        self.process = self.begin = self.end = self.code = None
        self.processor = 0.0
        self.failed, self.ran, self.crashed, self.hung = [], set(), False, False

    def count(self):
        return sum(len(t) for t in self.tests.values())

    def start(self, folder, extra=None):
        self.log = f'{folder}/{self.name}.log'
        self.xml = f'{folder}/{self.name}-swift-testing.xml'
        command = self.command
        if command is None:
            bundle = next(iter(self.tests))[0]
            names = []
            for (_, suite), tests in self.tests.items():
                one = '(' + '|'.join(escaped(t) for t in tests) + ')'
                names.append(f'{escaped(suite)}/{one}' if suite else one)
            pattern = f'^{escaped(bundle)}\\.({"|".join(names)})(/|$)'
            # The helper writes the results beside the name it is given, under this very name or with "-swift-testing" in it.
            command = helper(bundle, '--filter', pattern, '--xunit-output', self.xml)
        self.begin = time.monotonic()
        with open(self.log, 'w', encoding='utf-8') as out:
            self.process = subprocess.Popen(command, cwd=ROOT, env=dict(ENVIRONMENT, **(extra or {})), stdin=subprocess.DEVNULL,
                                            stdout=out, stderr=subprocess.STDOUT, start_new_session=True)

    def poll(self):
        """True when it has ended."""
        pid, status, usage = os.wait4(self.process.pid, os.WNOHANG)
        if pid == 0:
            if time.monotonic() - self.begin < LIMIT:
                return False
            subprocess.run(['/usr/bin/sample', str(self.process.pid), '1', '-file', self.log + '.sample'], capture_output=True)
            end(self.process)
            pid, status, usage = os.wait4(self.process.pid, 0)
            self.hung = os.WIFSIGNALED(status)  # it can have come to its end by itself while the sample was taken
        self.code = self.process.returncode = os.waitstatus_to_exitcode(status)
        self.end = time.monotonic()
        self.processor = usage.ru_utime + usage.ru_stime
        if self.tests:
            self.read()
        return True

    def read(self):
        if not os.path.exists(self.xml):
            self.crashed = not self.hung
            return
        try:
            cases = list(ET.parse(self.xml).getroot().iter('testcase'))
        except ET.ParseError:
            self.crashed = True
            return
        for case in cases:
            name = (case.get('classname', ''), case.get('name', ''))
            self.ran.add(name)
            if case.find('failure') is not None or case.find('error') is not None:
                self.failed.append(name)
        if self.code != 0 and not self.failed:
            self.crashed = True

    def text(self):
        try:
            with open(self.log, encoding='utf-8', errors='replace') as f:
                return COLOUR.sub('', f.read())
        except OSError:
            return ''

    def complaints(self, most=15):
        seen = []
        for line in self.text().splitlines():
            if re.search(r'✘|recorded an issue|Fatal error|error:|KeelApp CLI|rror ', line) and 'known issue' not in line and line not in seen:
                seen.append(line)
        return [line[:320] for line in seen[:most]]


class Costs:
    """What each suite took last time, in seconds of processor time. Copies that lie beside each other share the table."""

    def __init__(self):
        beside = os.path.dirname(ROOT)
        shared = os.path.exists(f'{beside}/check.lock')
        self.path = f'{beside}/check-costs.json' if shared else f'{ROOT}/.build/check-costs.json'
        try:
            with open(self.path, encoding='utf-8') as f:
                self.known = json.load(f)
        except (OSError, ValueError):
            self.known = {}

    def of(self, bundle, suite, count):
        return self.known.get(f'{bundle}.{suite}') or max(0.3, count * GUESSES.get(bundle, 0.15))

    def learn(self, parts):
        sums = collections.defaultdict(float)
        for part in parts:
            if part.command is not None:
                sums[part.name.rstrip('0123456789-')] += part.processor
                continue
            guess = {k: self.of(k[0], k[1], len(t)) for k, t in part.tests.items()}
            whole = sum(guess.values()) or 1
            for (bundle, suite), g in guess.items():
                sums[f'{bundle}.{suite}'] += part.processor * g / whole
        try:
            with open(self.path, encoding='utf-8') as f:
                self.known = json.load(f)  # another copy may have written meanwhile
        except (OSError, ValueError):
            pass
        self.known.update({k: round(v, 1) for k, v in sums.items()})
        with open(f'{self.path}.{os.getpid()}', 'w', encoding='utf-8') as f:
            json.dump(self.known, f, indent=0, sort_keys=True)
        os.replace(f'{self.path}.{os.getpid()}', self.path)


def parts_of(suites, costs, goal=GOAL):
    parts, small = [], collections.defaultdict(list)
    for (bundle, suite), tests in suites.items():
        cost = costs.of(bundle, suite, len(tests))
        if (cost > goal * 1.3 or suite in SPLIT) and len(tests) > 1:
            pieces = len(tests) if suite in SPLIT else min(len(tests), math.ceil(cost / goal))
            for k in range(pieces):
                mine = tests[k::pieces]
                parts.append(Part(f'{bundle}-{suite}-{k + 1}'.replace('/', '-'), cost * len(mine) / len(tests), {(bundle, suite): mine}))
        else:
            small[bundle].append((cost, suite, tests))
    for bundle, items in small.items():
        bins = []
        for cost, suite, tests in sorted(items, key=lambda i: -i[0]):
            room = next((b for b in bins if b.cost + cost <= goal), None)
            if room is None:
                room = Part('', 0)
                bins.append(room)
            room.tests[(bundle, suite)] = tests
            room.cost += cost
        for k, b in enumerate(bins):
            b.name = f'{bundle}-{k + 1}' if len(b.tests) > 1 else f'{bundle}-{next(iter(b.tests))[1] or "alone"}'.replace('/', '-')
        parts += bins
    return parts


def room(workers, running):
    """Up to three parts more at once as long as nobody else uses the computer; never more parts than it has cores."""
    others = os.getloadavg()[0] - running
    return max(workers, min(workers + 3, int(os.cpu_count() - max(0, others))))


def run(parts, folder, workers, extra=None):
    waiting = sorted(parts, key=lambda p: (-p.weight, -p.cost))
    running = []
    try:
        while waiting or running:
            for part in list(waiting):
                busy = sum(p.weight for p in running)
                if busy + part.weight <= room(workers, busy) or not running:
                    waiting.remove(part)
                    part.start(folder, extra)
                    running.append(part)
            time.sleep(0.05)
            for part in [p for p in running if p.poll()]:
                running.remove(part)
    except BaseException:
        for part in running:
            end(part.process)
        raise


def picture_names():
    with open(f'{ROOT}/docs/dev/snapshots.tsv', encoding='utf-8') as f:
        rows = [line.rstrip('\n').split('\t') for line in f if not line.startswith('#')]
    return [r[1].strip() for r in rows if len(r) > 1 and r[1].strip() not in ('', '-')]


def gather_pictures(folder):
    """The parts draw into folders of their own, because each of them writes a list of the texts it drew."""
    texts = []
    for k in range(1, PICTURE_PARTS + 1):
        part = f'{folder}/pictures/part-{k}'
        if not os.path.isdir(part):
            continue
        for name in os.listdir(part):
            if name == 'texts.tsv':
                with open(f'{part}/{name}', encoding='utf-8') as f:
                    texts.append(f.read())
            else:
                os.replace(f'{part}/{name}', f'{folder}/pictures/{name}')
        shutil.rmtree(part)
    with open(f'{folder}/pictures/texts.tsv', 'w', encoding='utf-8') as f:
        f.write(''.join(texts))


def again(failed, folder):
    """Runs each failed test alone, one after the other. Returns those that pass now and those that fail again."""
    steady, bad = [], []
    for k, (owner, test) in enumerate(failed):
        bundle, _, suite = owner.partition('.')
        part = Part(f'again-{k + 1}', 0, {(bundle, suite.replace('.', '/')): [test]})
        run([part], folder, 1)
        good = part.code == 0 and part.ran and not part.failed
        (steady if good else bad).append(f'{owner}/{test}')
        if not good:
            print('\n'.join('  ' + c for c in part.complaints()))
    return steady, bad


def everything(folder, packaging, workers):
    begin = time.monotonic()
    os.makedirs(f'{folder}/pictures', exist_ok=True)
    folder = os.path.realpath(folder)
    suites, costs = listed_tests(), Costs()
    extra = {}
    bundle = [(k, v) for k, v in suites.items() if 'BundlePackaging' in k[1]]
    for key, _ in bundle:
        del suites[key]
    parts = parts_of(suites, costs)
    if packaging:
        extra['KEEL_PICTURES_FOLDER'] = f'{folder}/pictures'
        parts.append(Part('packaging', 1000, dict(bundle), weight=min(PICTURE_PARTS, workers)))
    else:
        names, cost = picture_names(), costs.known.get('pictures', 200)
        for k in range(PICTURE_PARTS):
            only = [a for n in names[k::PICTURE_PARTS] for a in ('--only', n)]
            parts.append(Part(f'pictures-{k + 1}', cost / PICTURE_PARTS,
                              command=[f'{BIN}/KeelApp', '--snapshot', f'{folder}/pictures/part-{k + 1}', *only]))
    run(parts, folder, workers, extra)
    gather_pictures(folder)

    listed = {(f'{b}.{s}'.replace('/', '.').rstrip('.'), t) for p in parts for (b, s), tests in p.tests.items() for t in tests}
    ran = set().union(*(p.ran for p in parts)) if parts else set()
    missing = sorted(listed - ran)
    broken = [p for p in parts if p.crashed or p.hung or (p.command is not None and p.code != 0)]
    failed = [name for p in parts for name in p.failed]
    for part in parts:
        if part in broken or part.failed:
            what = 'took longer than %d s' % LIMIT if part.hung else f'exit {part.code}'
            print(f'{part.name}: {what}, {part.end - part.begin:.0f} s, {part.count()} tests')
            print('\n'.join('  ' + c for c in part.complaints() or part.text().splitlines()[-8:]))
    unsteady = []
    if failed and not broken and len(failed) <= 3:
        print(f'{len(failed)} test(s) failed: once more, alone')
        unsteady, still = again(failed, folder)
        failed = still
    if missing and not broken:
        print(f'{len(missing)} listed test(s) did not run: ' + ', '.join('/'.join(m) for m in missing[:10]))
    if not broken and not failed:
        costs.learn(parts)
    spent, seconds = sum(p.processor for p in parts), time.monotonic() - begin
    good = not (broken or failed or missing)
    longest = max(parts, key=lambda p: p.end - p.begin)
    print(f'tests: {"ok" if good else "FAILED"}, {len(ran & listed)} of {len(listed)} ran in {len(parts)} parts, {seconds:.0f} s '
          f'({spent:.0f} s of processor time; the longest part {longest.name} {longest.end - longest.begin:.0f} s)')
    for name in unsteady:
        print(f'unsteady: {name} failed while the others ran and passed alone')
    with open(f'{folder}/tests.json', 'w', encoding='utf-8') as f:
        json.dump({'good': good, 'ran': len(ran & listed), 'listed': len(listed), 'seconds': round(seconds), 'processor': round(spent),
                   'failed': [n if isinstance(n, str) else '/'.join(n) for n in failed], 'unsteady': unsteady,
                   'broken': [p.name for p in broken], 'missing': ['/'.join(m) for m in missing],
                   'parts': {p.name: [round(p.end - p.begin, 1), round(p.processor, 1), p.count()] for p in parts}}, f, indent=1)
    return 0 if good else 1


def a_place(cost):
    """Copies that stand beside each other share one computer: two of them run a longer list of single tests at the same time, up to four while its processors are not busy; the others wait in the order they came.
    A list of a few minutes does not wait behind the long ones: two places are kept for such lists."""
    beside = os.path.dirname(ROOT)
    if not os.path.exists(os.path.join(beside, 'build.sh')):
        return None
    short = cost <= SHORT
    queue = os.path.join(beside, 'tests-short.queue' if short else 'tests.queue')
    os.makedirs(queue, exist_ok=True)
    ticket = '%d-%d' % (time.time(), os.getpid())
    with open(os.path.join(queue, ticket), 'w') as f:
        f.write(os.path.basename(ROOT))
    told = False
    try:
        while True:
            for first in sorted(os.listdir(queue)):
                try:
                    os.kill(int(first.split('-')[1]), 0)
                    break
                except ProcessLookupError:
                    os.remove(os.path.join(queue, first))
            copies = 2 if short or os.getloadavg()[0] >= 1.5 * os.cpu_count() else 4
            for n in range(copies) if first == ticket else ():
                lock = open(os.path.join(beside, 'tests-%s%d.lock' % ('short-' if short else '', n + 1)), 'a')
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    return lock
                except OSError:
                    lock.close()
            if not told:
                print('other copies are running their tests: waiting for a place', flush=True)
                told = True
            time.sleep(2)
    finally:
        os.remove(os.path.join(queue, ticket))


def some(pattern, workers):
    begin, wanted = time.monotonic(), re.compile(pattern)
    suites = collections.OrderedDict()
    for (bundle, suite), tests in listed_tests().items():
        mine = [t for t in tests if wanted.search(f'{bundle}.{suite}/{t}' if suite else f'{bundle}.{t}')]
        if mine:
            suites[(bundle, suite)] = mine
    if not suites:
        print(f'no test matches {pattern}')
        return 1
    folder = f'{ROOT}/.build/tests-{os.getpid()}'
    os.makedirs(folder, exist_ok=True)
    parts = parts_of(suites, Costs(), 12)
    place = a_place(sum(p.cost for p in parts)) if len(parts) > 3 else None  # held until this process ends
    run(parts, folder, workers)
    bad = [p for p in parts if p.code != 0 or p.failed or p.crashed]
    for part in bad:
        print(f'{part.name}: exit {part.code}{", hangs" if part.hung else ""}; the whole log: {part.log}')
        print('\n'.join('  ' + c for c in part.complaints(40) or part.text().splitlines()[-12:]))
    print(f'{"FAILED" if bad else "passed"}: {sum(p.count() for p in parts)} tests in {len(parts)} parts, {time.monotonic() - begin:.0f} s')
    if not bad:
        shutil.rmtree(folder)
    return 1 if bad else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('what', choices=['all', 'only'])
    parser.add_argument('target', help='the folder for the logs, or the regular expression')
    parser.add_argument('--packaging', action='store_true')
    parser.add_argument('--workers', type=int, default=0)
    options = parser.parse_args()
    if options.what == 'only':
        # A computer that is far behind already gets two at once: more would only wait for memory and make tests with a clock fail.
        return some(options.target, options.workers or (2 if os.getloadavg()[0] > 2 * os.cpu_count() else 4))
    return everything(options.target, options.packaging, options.workers or int(os.environ.get('KEEL_CHECK_WORKERS') or 6))


if __name__ == '__main__':
    sys.stdout.reconfigure(line_buffering=True)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))  # so that the parts are ended with it
    sys.exit(main())
