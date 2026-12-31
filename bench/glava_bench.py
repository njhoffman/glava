#!/usr/bin/env python3
"""Benchmark GLava's render loop and track results over time.

Each module runs with vsync and the frame limiter off, fed the same
deterministic signal through the FIFO audio backend, and reports frame
times through GLAVA_BENCH_FRAMES (see glava/bench.h). Results are
machine-specific: they are stored per machine (GPU + CPU) in
bench/results/<machine>.jsonl, and a chosen run in
bench/baselines/<machine>.json is what `compare` measures against.

  glava_bench.py run [--baseline]    measure, append to the history
  glava_bench.py compare [--check]   newest result vs the baseline
  glava_bench.py history [MODULE]    one metric over the recorded runs
"""

import argparse
import datetime
import json
import math
import os
import platform
import re
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BENCH_DIR = os.path.join(ROOT, 'bench')
SCHEMA = 1

SAMPLE_RATE = 44100
# Stereo frames per write: one glava FIFO read (setsamplesize 1024 = 256 stereo
# frames). Larger bursts make the FIFO backend's adaptive poll timeout fire
# between bursts and push silent updates, which makes UPS and frame times noisy.
CHUNK = 256

# Tolerances for `compare`: (metric, direction, percent). Direction +1 means
# higher is better. Set from two baselines of the same commit (GTX 960, 5 runs
# each): fps moved up to 7.8%, p50 3.5%, p95 9.2%, p99 30%, cpu per frame 5.8%,
# first frame 24%, so tail latency and startup get the most room. CPU is judged
# per frame (cpu_ms): the frame limiter is off, so cpu_pct rises with fps.
TOLERANCES = [
    ('fps',            +1, 12.0),
    ('frame_ms.p50',   -1, 10.0),
    ('frame_ms.p95',   -1, 20.0),
    ('frame_ms.p99',   -1, 35.0),
    ('cpu_ms',         -1, 15.0),
    ('first_frame_ms', -1, 35.0),
]
NOISY_SPREAD = 15.0  # fps spread across runs (percent) above which a module is reported as noisy


# signal

def signal_chunk(index, frames=CHUNK):
    """Deterministic stereo s16le audio: three partials with slow amplitude
    sweeps plus seeded noise, different in each channel. `index` is the
    chunk number, so any chunk can be generated independently."""
    out = bytearray()
    start = index * frames
    for i in range(frames):
        n = start + i
        t = n / SAMPLE_RATE
        env = 0.5 + 0.5 * math.sin(2 * math.pi * 0.25 * t)
        left = (0.40 * env * math.sin(2 * math.pi * 110 * t)
                + 0.25 * math.sin(2 * math.pi * 880 * t + 1.0)
                + 0.15 * (1 - env) * math.sin(2 * math.pi * 3520 * t))
        right = (0.40 * (1 - env) * math.sin(2 * math.pi * 165 * t)
                 + 0.25 * math.sin(2 * math.pi * 1320 * t + 2.0)
                 + 0.15 * env * math.sin(2 * math.pi * 5280 * t))
        # xorshift-style hash for repeatable noise
        h = (n * 2654435761) & 0xffffffff
        h ^= h >> 15
        noise = ((h & 0xffff) / 0xffff - 0.5) * 0.1
        out += struct.pack('<hh', int(max(-1, min(1, left + noise)) * 32000),
                           int(max(-1, min(1, right - noise)) * 32000))
    return bytes(out)


class SignalWriter(threading.Thread):
    """Writes the signal into a FIFO in real time until stopped or the reader closes."""

    def __init__(self, path):
        super().__init__(daemon=True)
        self.path = path
        self.stop = threading.Event()
        self.chunks = [signal_chunk(i) for i in range(256)]  # ~1.5 s loop, precomputed

    def run(self):
        try:
            fd = os.open(self.path, os.O_WRONLY)
        except OSError:
            return
        period = CHUNK / SAMPLE_RATE
        next_t = time.monotonic()
        i = 0
        try:
            while not self.stop.is_set():
                os.write(fd, self.chunks[i % len(self.chunks)])
                i += 1
                next_t += period
                delay = next_t - time.monotonic()
                if delay > 0:
                    time.sleep(delay)
        except (BrokenPipeError, OSError):
            pass
        finally:
            os.close(fd)


# machine

def _slug(text):
    text = re.sub(r'\(.*?\)|/.*$|\b(tm|r)\b', ' ', text.lower())
    return re.sub(r'[^a-z0-9]+', '-', text).strip('-')


def machine_info():
    info = {'gpu': 'unknown', 'gl_version': 'unknown', 'cpu': platform.processor() or 'unknown',
            'kernel': platform.release()}
    try:
        with open('/proc/cpuinfo') as f:
            for line in f:
                if line.startswith('model name'):
                    info['cpu'] = line.split(':', 1)[1].strip()
                    break
    except OSError:
        pass
    try:
        out = subprocess.run(['glxinfo', '-B'], check=False, capture_output=True, text=True, timeout=10).stdout
        for line in out.splitlines():
            if 'OpenGL renderer string' in line:
                info['gpu'] = line.split(':', 1)[1].strip()
            elif 'OpenGL core profile version string' in line or (
                    'OpenGL version string' in line and info['gl_version'] == 'unknown'):
                info['gl_version'] = line.split(':', 1)[1].strip()
    except (OSError, subprocess.SubprocessError):
        pass
    info['key'] = machine_key(info)
    return info


def machine_key(info):
    return '{}_{}'.format(_slug(info['gpu'])[:40], _slug(info['cpu'])[:40])


# running

def parse_bench_line(text):
    """The GLAVA_BENCH report from glava's stderr, or None."""
    for line in text.splitlines():
        if line.startswith('GLAVA_BENCH '):
            return json.loads(line[len('GLAVA_BENCH '):])
    return None


def glava_version(glava):
    out = subprocess.run([glava, '--version'], check=False, capture_output=True, text=True).stdout.strip()
    m = re.search(r'\bv?(\d+\.\d+\.\d+\S*)', out)
    return m.group(1) if m else out


def git_commit():
    try:
        rev = subprocess.run(['git', '-C', ROOT, 'rev-parse', '--short', 'HEAD'],
                             capture_output=True, text=True, check=True).stdout.strip()
        dirty = subprocess.run(['git', '-C', ROOT, 'status', '--porcelain', '--untracked-files=no'],
                               check=False, capture_output=True, text=True).stdout.strip()
        return rev + ('-dirty' if dirty else '')
    except (OSError, subprocess.CalledProcessError):
        return 'unknown'


def run_once(glava, module, args, fifo):
    width, height = args.size.split('x')
    requests = [
        f'mod {module}',
        f'setsource {fifo}',
        'setswap 0',
        'setframerate 0',
        'setprintframes false',
        'setfullscreencheck false',
        f'setgeometry 0 0 {width} {height}',
        'setopacity none',
        'setfloating true',
    ]
    cmd = [glava, '-a', 'fifo']
    for r in requests:
        cmd += ['-r', r]
    env = dict(os.environ, GLAVA_BENCH_FRAMES=str(args.frames), GLAVA_BENCH_WARMUP=str(args.warmup))
    writer = SignalWriter(fifo)
    writer.start()
    try:
        proc = subprocess.run(cmd, cwd=os.path.join(ROOT, 'glava'), env=env, check=False, capture_output=True,
                              text=True, timeout=args.timeout)
        output = proc.stderr + proc.stdout
    except subprocess.TimeoutExpired as e:
        output = (e.stderr or b'').decode() if isinstance(e.stderr, bytes) else (e.stderr or '')
    finally:
        writer.stop.set()
        # unblock a writer still waiting for glava to open the FIFO
        try:
            fd = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)
            os.close(fd)
        except OSError:
            pass
        writer.join(timeout=5)
    report = parse_bench_line(output)
    if report is None:
        tail = '\n'.join(output.strip().splitlines()[-5:])
        raise RuntimeError(f'{module}: no GLAVA_BENCH report\n{tail}')
    return report


def _show(path):
    rel = os.path.relpath(path, ROOT)
    return path if rel.startswith('..') else rel


def _get(d, dotted):
    if dotted == 'cpu_ms':
        # milliseconds of CPU per frame; derived, so records from before it have it too
        return 10.0 * d['cpu_pct'] / d['fps'] if d['fps'] else 0.0
    for part in dotted.split('.'):
        d = d[part]
    return d


def aggregate(reports):
    """Median of each metric over the runs, plus the fps spread."""
    out = {'runs': len(reports)}
    for key in ('fps', 'ups', 'cpu_pct', 'first_frame_ms'):
        out[key] = round(statistics.median(r[key] for r in reports), 3)
    out['frame_ms'] = {k: round(statistics.median(r['frame_ms'][k] for r in reports), 4)
                       for k in ('mean', 'p50', 'p95', 'p99', 'max')}
    fps = [r['fps'] for r in reports]
    out['spread_pct'] = round(100 * (max(fps) - min(fps)) / statistics.median(fps), 2) if fps else 0
    out['skipped'] = sum(r['skipped'] for r in reports)
    out['complete'] = all(r['complete'] for r in reports)
    return out


def unreliable(m):
    """Why a module's numbers do not count (frames skipped by a hidden window, a run cut short), or ''."""
    why = []
    if m.get('skipped'):
        why.append(f"{m['skipped']} frames skipped: window hidden?")
    if not m.get('complete', True):
        why.append('a run ended before its last frame')
    return ', '.join(why)


def default_modules(glava):
    out = subprocess.run([glava, '--list=modules'], cwd=os.path.join(ROOT, 'glava'),
                         check=False, capture_output=True, text=True).stdout
    return [line.split('\t')[0] for line in out.splitlines() if line and not line.startswith('test\t')]


def cmd_run(args):
    glava = os.path.abspath(args.glava)
    if not os.access(glava, os.X_OK):
        sys.exit(f'glava binary not found: {glava} (just bench builds build-bench/)')
    if not os.environ.get('DISPLAY'):
        sys.exit('DISPLAY is not set: the benchmark needs an X server')
    if 'standalone' not in subprocess.run([glava, '--version'], check=False, capture_output=True, text=True).stdout:
        sys.exit(f'{glava} is not a standalone build; configure it with -Dstandalone=true')
    modules = args.modules.split(',') if args.modules else default_modules(glava)
    machine = machine_info()
    record = {
        'schema': SCHEMA,
        'date': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),  # noqa: UP017 (datetime.UTC needs Python 3.11)
        'version': glava_version(glava),
        'commit': git_commit(),
        'label': args.label,
        'machine': machine,
        'settings': {'frames': args.frames, 'warmup': args.warmup, 'runs': args.runs,
                     'size': args.size, 'audio': 'fifo'},
        'modules': {},
    }
    failed = {}
    interrupted = False
    with tempfile.TemporaryDirectory(prefix='glava-bench.') as tmp:
        fifo = os.path.join(tmp, 'audio.fifo')
        os.mkfifo(fifo)
        for module in modules:
            reports = []
            try:
                for i in range(args.runs):
                    print(f'  {module:<8} run {i + 1}/{args.runs}', file=sys.stderr, flush=True)
                    reports.append(run_once(glava, module, args, fifo))
            except RuntimeError as e:
                # the other modules' numbers are still good: go on, and record them
                print(e, file=sys.stderr, flush=True)
                failed[module] = str(e).splitlines()[0]
                continue
            except KeyboardInterrupt:
                interrupted = True
                break
            record['modules'][module] = aggregate(reports)
            m = record['modules'][module]
            why = unreliable(m)
            note = f'  (unreliable: {why})' if why else ''
            print(f"{module:<8} {m['fps']:9.1f} fps  p50 {m['frame_ms']['p50']:6.3f} ms  "
                  f"p99 {m['frame_ms']['p99']:6.3f} ms  cpu {m['cpu_pct']:5.1f}%  "
                  f"first frame {m['first_frame_ms']:6.0f} ms{note}", flush=True)

    if failed:
        record['failed'] = failed
    if interrupted:
        print('interrupted: the module being measured and those after it are not recorded', file=sys.stderr)
    if failed:
        print(f"failed: {', '.join(failed)}", file=sys.stderr)
    status = 130 if interrupted else 1 if failed else 0
    if not record['modules']:
        print('nothing measured, nothing recorded', file=sys.stderr)
        return status or 1

    results = os.path.join(args.dir, 'results', machine['key'] + '.jsonl')
    os.makedirs(os.path.dirname(results), exist_ok=True)
    with open(results, 'a') as f:
        f.write(json.dumps(record, sort_keys=True) + '\n')
    print(f'appended to {_show(results)}')
    bad = [m for m, v in record['modules'].items() if unreliable(v)]
    if (args.baseline or args.baseline_add) and (status or bad):
        print(f"the baseline is unchanged: {'unreliable: ' + ', '.join(bad) if bad else 'not every module was measured'}",
              file=sys.stderr)
        return status or 1
    if args.baseline_add:
        # the modules measured now join the baseline; the others keep their numbers (re-measuring them would
        # re-baseline them). Each added one records the version it was measured at
        path = baseline_path(args.dir, machine['key'])
        if not os.path.exists(path):
            sys.exit(f'no baseline at {_show(path)} to add to (run --baseline first)')
        with open(path) as f:
            baseline = json.load(f)
        if baseline['settings'] != record['settings']:
            sys.exit('settings differ from the baseline\'s ({}): measure with the same --frames, --warmup, --size'
                     .format(baseline['settings']))
        for module, m in record['modules'].items():
            if module in baseline['modules']:
                print(f'{module} is in the baseline already: kept (re-baseline it with --baseline)', file=sys.stderr)
                continue
            baseline['modules'][module] = m
            baseline.setdefault('added', {})[module] = {k: record[k] for k in ('version', 'commit', 'date', 'label')}
        with open(path, 'w') as f:
            json.dump(baseline, f, indent=2, sort_keys=True)
            f.write('\n')
        print(f'added to the baseline: {_show(path)}')
    elif args.baseline:
        path = baseline_path(args.dir, machine['key'])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            json.dump(record, f, indent=2, sort_keys=True)
            f.write('\n')
        print(f'baseline written to {_show(path)}')
    return status


# comparing

def baseline_path(base_dir, key):
    return os.path.join(base_dir, 'baselines', key + '.json')


def load_history(base_dir, key):
    path = os.path.join(base_dir, 'results', key + '.jsonl')
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return [json.loads(line) for line in f if line.strip()]


def compare(baseline, current):
    """Rows of (module, metric, base, cur, delta_pct, status) for metrics in both."""
    rows = []
    for module, cur in current['modules'].items():
        base = baseline['modules'].get(module)
        if base is None:
            rows.append((module, '-', None, None, None, 'new'))
            continue
        for metric, direction, tol in TOLERANCES:
            try:
                b, c = _get(base, metric), _get(cur, metric)
            except KeyError:
                continue
            if not b:
                continue
            delta = 100.0 * (c - b) / b
            better = delta * direction
            if better < -tol:
                status = 'REGRESSION'
            elif better > tol:
                status = 'improved'
            else:
                status = 'ok'
            rows.append((module, metric, b, c, delta, status))
    return rows


def _color(enabled):
    def paint(code, text):
        return f'\033[{code}m{text}\033[0m' if enabled else text
    return paint


def cmd_compare(args):
    key = args.machine or machine_info()['key']
    if args.baseline_file:
        with open(args.baseline_file) as f:
            baseline = json.load(f)
    else:
        path = baseline_path(args.dir, key)
        if not os.path.exists(path):
            sys.exit(f'no baseline for {key} (glava_bench.py run --baseline)')
        with open(path) as f:
            baseline = json.load(f)
    if args.current_file:
        with open(args.current_file) as f:
            current = json.load(f)
    else:
        history = load_history(args.dir, key)
        if not history:
            sys.exit(f'no results for {key} (glava_bench.py run)')
        current = history[-1]
    if baseline['settings'] != current['settings']:
        print('warning: settings differ: baseline {}, current {}'.format(baseline['settings'], current['settings']), file=sys.stderr)
    paint = _color(args.color == 'always' or (args.color == 'auto' and sys.stdout.isatty()
                                              and not os.environ.get('NO_COLOR')))
    print('baseline {} ({}, {})  vs  current {} ({}, {})'.format(baseline['version'], baseline['commit'], baseline['date'][:10],
             current['version'], current['commit'], current['date'][:10]))
    rows = compare(baseline, current)
    regressions = 0
    last = None
    for module, metric, b, c, delta, status in rows:
        if status == 'new':
            print(f'{module:<8} (no baseline)')
            continue
        if status == 'REGRESSION':
            regressions += 1
        code = {'REGRESSION': '1;31', 'improved': '32', 'ok': '2'}[status]
        name = module if module != last else ''
        print(f'{name:<8} {metric:<15} {b:10.3f} -> {c:10.3f}  {delta:+7.1f}%  {paint(code, status)}')
        last = module
    # numbers that do not count cannot pass, whatever they are
    unsure = 0
    for name, r in (('current', current), ('baseline', baseline)):
        for m, v in r['modules'].items():
            why = unreliable(v) if m in current['modules'] else ''
            if why:
                unsure += 1
                print(f"{m:<8} {paint('1;31', 'UNRELIABLE')} in the {name} ({why}); measure it again")
    for m, why in current.get('failed', {}).items():
        unsure += 1
        print(f"{m:<8} {paint('1;31', 'FAILED')} in the current run ({why})")
    noisy = [m for m, v in current['modules'].items() if v.get('spread_pct', 0) > NOISY_SPREAD]
    if noisy:
        print(f"noisy runs (fps spread > {NOISY_SPREAD:g}%): {', '.join(noisy)}; rerun with more --runs")
    print(f"{regressions} regression{'' if regressions == 1 else 's'}")
    return 1 if args.check and (regressions or unsure) else 0


def cmd_history(args):
    key = args.machine or machine_info()['key']
    history = load_history(args.dir, key)
    if not history:
        sys.exit(f'no results for {key}')
    modules = [args.module] if args.module else sorted({m for r in history for m in r['modules']})
    header = '  '.join(f'{m:>10}' for m in modules)
    print(f"{'date':<20} {'version':<10} {'commit':<12} {header}")
    for r in history:
        cells = []
        for m in modules:
            v = r['modules'].get(m)
            cells.append(f'{_get(v, args.metric):10.2f}' if v else f"{'-':>10}")
        print(f"{r['date']:<20} {r['version']:<10} {r['commit']:<12} {'  '.join(cells)}")
    print(f'metric: {args.metric}')
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    p.add_argument('--dir', default=BENCH_DIR, help='results and baselines directory (default bench/)')
    sub = p.add_subparsers(dest='command', required=True)

    r = sub.add_parser('run', help='measure every module and append the result')
    r.add_argument('--glava', default=os.path.join(ROOT, 'build-bench', 'glava'),
                   help='standalone release build to measure (default build-bench/glava)')
    r.add_argument('--modules', help='comma-separated modules (default: all but test)')
    r.add_argument('--runs', type=int, default=5, help='runs per module; the median is kept (default 5)')
    r.add_argument('--frames', type=int, default=2000, help='measured frames per run (default 2000)')
    r.add_argument('--warmup', type=int, default=200, help='frames skipped first (default 200)')
    r.add_argument('--size', default='800x600', help='window size (default 800x600)')
    r.add_argument('--timeout', type=float, default=120, help='seconds per run before giving up')
    r.add_argument('--label', default='', help='free-form note stored with the result')
    r.add_argument('--baseline', action='store_true', help='also store this run as the baseline')
    r.add_argument('--baseline-add', action='store_true',
                   help='add the modules measured (those not in it yet) to the baseline, keeping the others')
    r.set_defaults(func=cmd_run)

    c = sub.add_parser('compare', help='compare the newest result with the baseline')
    c.add_argument('--machine', help='machine key (default: this machine)')
    c.add_argument('--baseline-file', help='baseline JSON instead of bench/baselines/<machine>.json')
    c.add_argument('--current-file', help='result JSON instead of the newest recorded run')
    c.add_argument('--check', action='store_true', help='exit 1 when anything regressed, failed or was measured unreliably')
    c.add_argument('--color', choices=['auto', 'always', 'never'], default='auto')
    c.set_defaults(func=cmd_compare)

    h = sub.add_parser('history', help='one metric across the recorded runs')
    h.add_argument('module', nargs='?')
    h.add_argument('--metric', default='fps', help='e.g. fps, cpu_pct, frame_ms.p99 (default fps)')
    h.add_argument('--machine', help='machine key (default: this machine)')
    h.set_defaults(func=cmd_history)

    s = sub.add_parser('machine', help="print this machine's key and details")
    s.set_defaults(func=lambda a: print(json.dumps(machine_info(), indent=2)) or 0)

    args = p.parse_args(argv)
    return args.func(args)


if __name__ == '__main__':
    sys.exit(main())
