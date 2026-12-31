# Benchmarks

`bench/glava_bench.py` measures GLava's render loop so changes can be checked for speed
regressions and improvements over time.

```sh
just bench               # measure, append to bench/results/<machine>.jsonl
just bench-compare       # newest result vs this machine's baseline; exit 1 on a regression or an unreliable run
just bench-history bars  # fps over every recorded run (--metric frame_ms.p99, cpu_ms, ...)
just bench-baseline      # measure and make the result this machine's baseline
just bench --baseline-add  # measure; modules the baseline lacks join it, the others keep their numbers
```

The script needs Python 3.8 or later and nothing outside its standard library.

## What a run does

- Builds `build-bench/` (standalone, release) and runs each module (all but `test`, or `--modules`).
- Feeds every run the same audio: a deterministic stereo signal (three partials with slow
  amplitude sweeps plus seeded noise) written in real time at 44.1 kHz into a FIFO, read
  through `-a fifo`. No PulseAudio, no dependence on what is playing.
- Disables vsync and the frame limiter (`setswap 0`, `setframerate 0`), uses an 800x600
  window with `setopacity none`, so the number is how fast GLava can go, not the refresh rate.
- `GLAVA_BENCH_FRAMES` / `GLAVA_BENCH_WARMUP` (see `glava/bench.h`) make glava skip the
  warmup frames, time the next N frames, print one `GLAVA_BENCH {json}` line and exit.
- Each module runs `--runs` times (default 5); the median of each metric is kept.
- A module that fails is reported and left out: the others are still measured and recorded, and the exit status is 1.
  Ctrl-C records the modules finished so far. A baseline is only written from a run in which every module was measured
  reliably.

## Metrics

| Metric | Meaning | Better |
|---|---|---|
| `fps` | frames per second over the measured frames (1 / mean frame time) | higher |
| `frame_ms.p50/p95/p99/max` | frame time percentiles: the interval between consecutive rendered frames, including the audio copy and buffer swap | lower |
| `cpu_pct` | process CPU time (all threads) / wall time while measuring; 100 = one core. Rises with `fps`, since nothing limits the frame rate, so `compare` does not judge it | n/a |
| `cpu_ms` | CPU time per frame in milliseconds, worked out from the two (`10 * cpu_pct / fps`); not stored | lower |
| `ups` | audio updates per second; bounded by the signal rate and `setsamplesize`, so it should stay constant | n/a |
| `first_frame_ms` | `glava_entry` start to the first rendered frame: shader compile, window and context creation | lower |
| `spread_pct` | (max - min) / median fps across runs; `compare` reports modules over 15% as noisy | lower |
| `skipped` | frames not rendered because the window was hidden; any skip makes the run unreliable, and `compare --check` fail | 0 |

`compare` flags a metric as a regression when it is worse than the baseline by more than its
tolerance: fps 12%, p50 10%, p95 20%, p99 35%, CPU per frame 15%, first frame 35% (`TOLERANCES` in the
script). They come from two full runs of the same commit, which differed by up to: fps 7.8%,
p50 3.5%, p95 9.2%, p99 30%, CPU per frame 5.8%, first frame 24%. A change smaller than that cannot be
told apart from noise with 5 runs; use `--runs 10` (or more) to look for smaller effects, and
confirm a flagged regression by running again before acting on it.

## Machines

Results only compare on the same hardware and driver. Each record carries the GPU, GL version,
CPU and kernel, and files are keyed by GPU + CPU (`glava_bench.py machine` prints the key).
A driver update changes results without a code change: re-baseline after one, and say so with
`--label`.

## Keeping numbers stable

- The window must stay visible and unobscured: a hidden window stops rendering (`skipped`).
- Close GPU-heavy applications; the compositor and other GL clients share the GPU.
- Use `--runs 10` when `spread_pct` is high. Compare runs made with the same `--frames`,
  `--warmup` and `--size` (compare warns when the settings differ).
- The benchmark cannot run in CI: it needs a real X server and GPU.

## Files

- `results/<machine>.jsonl`: every run, one JSON object per line (append-only history).
- `baselines/<machine>.json`: the run `compare` measures against.
