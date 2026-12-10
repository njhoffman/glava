#!/usr/bin/env bats
# bench/glava_bench.py (comparison, history, signal) and GLAVA_BENCH_FRAMES.
# The render test opens a window, so it only runs with GLAVA_TEST_RENDER=1.

load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

BENCH=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}/bench/glava_bench.py
FIX=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}/tests/fixtures/bench

bench() { python3 -I "$BENCH" "$@"; }

@test "compare: a run within tolerance passes --check" {
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$FIX/same.json" --check --color=never
    [ "$status" -eq 0 ]
    [[ $output == *"0 regressions"* ]]
    [[ $output != *REGRESSION* ]]
}

@test "compare: a slower run fails --check and names the metrics" {
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$FIX/slower.json" --check --color=never
    [ "$status" -eq 1 ]
    [[ $output == *"2 regressions"* ]]
    grep -E 'bars +fps +500\.000 -> +400\.000 +-20\.0% +REGRESSION' <<< "$output"
    grep -E 'frame_ms\.p50 +1\.000 -> +1\.300 +\+30\.0% +REGRESSION' <<< "$output"
}

@test "compare: CPU is judged per frame, so more frames per second is no CPU regression" {
    local mod='import json,sys; d=json.load(open(sys.argv[1])); w=d["modules"]["wave"]; w["fps"]=float(sys.argv[2]); w["cpu_pct"]=float(sys.argv[3]); print(json.dumps(d))'
    # half again the frames for 40% more CPU: less per frame
    python3 -c "$mod" "$FIX/baseline.json" 900 70 > "$SANDBOX/fast.json"
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$SANDBOX/fast.json" --check --color=never
    [ "$status" -eq 0 ]
    grep -E 'cpu_ms +0\.833 -> +0\.778 ' <<< "$output"
    # the same frames for 40% more CPU
    python3 -c "$mod" "$FIX/baseline.json" 600 70 > "$SANDBOX/hungry.json"
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$SANDBOX/hungry.json" --check --color=never
    [ "$status" -eq 1 ]
    [[ $output == *"1 regression"* ]]
    grep -E 'cpu_ms +0\.833 -> +1\.167 +\+40\.0% +REGRESSION' <<< "$output"
}

@test "compare: without --check a regression still exits 0" {
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$FIX/slower.json" --color=never
    [ "$status" -eq 0 ]
}

@test "compare: faster runs are reported as improved" {
    run bench compare --baseline-file "$FIX/baseline.json" --current-file "$FIX/faster.json" --check --color=never
    [ "$status" -eq 0 ]
    grep -E 'wave +fps .* improved' <<< "$output"
}

@test "compare: uses bench/baselines and the newest result for a machine" {
    local dir=$SANDBOX/benchdir key=test-gpu_test-cpu
    mkdir -p "$dir/baselines" "$dir/results"
    cp "$FIX/baseline.json" "$dir/baselines/$key.json"
    python3 -c 'import json,sys; [print(json.dumps(json.load(open(f)))) for f in sys.argv[1:]]' \
        "$FIX/same.json" "$FIX/slower.json" > "$dir/results/$key.jsonl"
    run bench --dir "$dir" compare --machine "$key" --check --color=never
    [ "$status" -eq 1 ]
    [[ $output == *"ccccccc"* ]]
}

@test "compare: a missing baseline is an error" {
    run bench --dir "$SANDBOX/empty" compare --machine nothing
    [ "$status" -ne 0 ]
    [[ $output == *"no baseline for nothing"* ]]
}

@test "history: one row per recorded run" {
    local dir=$SANDBOX/benchdir key=test-gpu_test-cpu
    mkdir -p "$dir/results"
    python3 -c 'import json,sys; [print(json.dumps(json.load(open(f)))) for f in sys.argv[1:]]' \
        "$FIX/baseline.json" "$FIX/slower.json" > "$dir/results/$key.jsonl"
    run bench --dir "$dir" history bars --machine "$key"
    [ "$status" -eq 0 ]
    grep -E 'aaaaaaa +500\.00' <<< "$output"
    grep -E 'ccccccc +400\.00' <<< "$output"
}

@test "signal is deterministic and the right size" {
    run python3 -I -c "
import importlib.util, hashlib
spec = importlib.util.spec_from_file_location('b', '$BENCH')
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
a, c = b.signal_chunk(3), b.signal_chunk(3)
assert a == c and len(a) == b.CHUNK * 4, len(a)
assert b.signal_chunk(4) != a
print(hashlib.sha256(a).hexdigest()[:12])
"
    [ "$status" -eq 0 ]
}

@test "GLAVA_BENCH report line parses" {
    run python3 -I -c "
import importlib.util
spec = importlib.util.spec_from_file_location('b', '$BENCH')
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
r = b.parse_bench_line('noise\nGLAVA_BENCH {\"frames\": 3, \"fps\": 1.5, \"frame_ms\": {\"p50\": 2}}\nmore')
assert r['frames'] == 3 and r['frame_ms']['p50'] == 2
assert b.parse_bench_line('nothing here') is None
"
    [ "$status" -eq 0 ]
}

@test "machine key is a stable slug" {
    run python3 -I -c "
import importlib.util
spec = importlib.util.spec_from_file_location('b', '$BENCH')
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
print(b.machine_key({'gpu': 'NVIDIA GeForce GTX 960/PCIe/SSE2', 'cpu': 'AMD Ryzen 5 1600 Six-Core Processor'}))
"
    [ "$output" = "nvidia-geforce-gtx-960_amd-ryzen-5-1600-six-core-processor" ]
}

@test "GLAVA_BENCH_FRAMES renders, reports and exits (GLAVA_TEST_RENDER=1)" {
    [ "${GLAVA_TEST_RENDER:-}" = 1 ] || skip "opens a window; set GLAVA_TEST_RENDER=1"
    [ "$STANDALONE" = 1 ] || skip "needs a standalone build"
    cd "$SRCDIR/glava"
    GLAVA_BENCH_FRAMES=50 GLAVA_BENCH_WARMUP=10 run timeout 60 "$GLAVA" \
        -r 'setswap 0' -r 'setprintframes false' -r 'setgeometry 0 0 320 240'
    [ "$status" -eq 0 ]
    local line
    line=$(grep '^GLAVA_BENCH ' <<< "$output")
    python3 -c 'import json,sys; r=json.loads(sys.argv[1][12:]); assert r["frames"]==50 and r["complete"] and r["fps"]>0, r' "$line"
}
