#!/bin/bash
# Runs already built tests and keeps talking while it does.
#
#   run-tests.sh <name> <simulator udid> <silence limit, seconds> [xcodebuild test selection...]
#
# Writes to $RESULTS/<name>/: test.log (everything), tests.xcresult, and, when the run goes silent,
# stall/ (what the app's threads were doing, the simulator's screen and log).
# Exit status: xcodebuild's own, or 124 when the run was stopped because nothing happened.
#
# Two limits, from the inside out:
#   1. XCTest's per-test allowance. A test past it fails with a spindump and the rest still run.
#   2. The silence limit, for what XCTest can't see (the app never launches, the runner dies).
# The workflow's step and job limits sit above both and leave time to upload.
set -uo pipefail
name=$1; udid=$2; silence=$3; shift 3
out="$RESULTS/$name"; log="$out/test.log"
rm -rf "$out"; mkdir -p "$out"; : > "$log"

run=$(ls "$PRODUCTS"/*.xctestrun 2>/dev/null | head -1)
[ -n "$run" ] || { echo "::error::no .xctestrun in $PRODUCTS: build-for-testing has to run first"; exit 66; }

# NSUnbufferedIO: xcodebuild otherwise holds its output back when it isn't writing to a terminal.
NSUnbufferedIO=YES xcodebuild test-without-building -xctestrun "$run" -destination "id=$udid" \
  -resultBundlePath "$out/tests.xcresult" -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance "${TEST_ALLOWANCE:-120}" \
  -maximum-test-execution-time-allowance "${TEST_ALLOWANCE_MAX:-600}" "$@" > "$log" 2>&1 &
pid=$!

# RECORD=1: the simulator's screen while the tests run, for judging motion.
film=
if [ -n "${RECORD:-}" ]; then xcrun simctl io "$udid" recordVideo --codec h264 --force "$out/$name.mov" >/dev/null 2>&1 & film=$!; fi

# The live view: which test is running, results, measurements, failures. The full log is the artifact.
( tail -n +1 -f "$log" & echo $! > "$out/.tail"; wait ) 2>/dev/null \
  | grep --line-buffered -E "^Test (Suite|Case)|: error:|error: |Executed [0-9]+ test|PERF |theme fade|SHOT |Restarting after|\*\* TEST" &

diagnose() {
  mkdir -p "$out/stall"
  echo "::group::Stalled: what was running"
  echo "Last test started: $(grep -E "^Test Case .* started" "$log" | tail -1)"
  ps -axo pid,pcpu,pmem,etime,command | grep -E "CertSigner|xctest|testmanagerd" | grep -v grep | cut -c1-200 | tee "$out/stall/processes.txt"
  app=$(pgrep -f "CertSigner.app/CertSigner" | head -1)
  if [ -n "$app" ]; then
    sample "$app" 5 -file "$out/stall/app-threads.txt" >/dev/null 2>&1 || true
    sed -n '/Call graph/,/Total number/p' "$out/stall/app-threads.txt" 2>/dev/null | head -90
  else
    echo "The app isn't running."
  fi
  xcrun simctl io "$udid" screenshot "$out/stall/screen.png" >/dev/null 2>&1 || true
  xcrun simctl spawn "$udid" log show --last 5m --style compact --predicate 'process == "CertSigner"' 2>/dev/null | tail -2000 > "$out/stall/app.log" || true
  echo "::endgroup::"
}

began=$SECONDS; size=0; quiet=$SECONDS; spoke=$SECONDS; stalled=0
while kill -0 "$pid" 2>/dev/null; do
  sleep 5
  now=$(stat -f %z "$log")
  if [ "$now" != "$size" ]; then size=$now; quiet=$SECONDS; fi
  if [ $((SECONDS - spoke)) -ge 60 ]; then
    spoke=$SECONDS
    echo "[$name $((SECONDS - began)) s, silent $((SECONDS - quiet)) s] $(grep -E "^Test Case .* started" "$log" | tail -1)"
  fi
  if [ $((SECONDS - quiet)) -ge "$silence" ]; then
    stalled=1
    echo "::error::$name: no output for $silence s. $(grep -E "^Test Case .* started" "$log" | tail -1)"
    diagnose
    kill -TERM "$pid"; for _ in $(seq 1 12); do kill -0 "$pid" 2>/dev/null || break; sleep 5; done
    kill -KILL "$pid" 2>/dev/null
    xcrun simctl terminate "$udid" com.certsigner.app >/dev/null 2>&1 || true # the next group starts clean
    break
  fi
done
wait "$pid"; status=$?
if [ -n "$film" ]; then kill -INT "$film" 2>/dev/null; wait "$film" 2>/dev/null; fi
sleep 1; kill "$(cat "$out/.tail")" 2>/dev/null; rm -f "$out/.tail"
[ $stalled = 1 ] && status=124

echo "=== $name: exit $status after $((SECONDS - began)) s ==="
grep -E "^Test Case .*failed|: error:|Executed [0-9]+ test" "$log" | sort -u | head -80
{
  echo "### $name: $([ $status = 0 ] && echo passed || echo "failed ($status)")"
  grep -E "Executed [0-9]+ test" "$log" | tail -1
  grep -E "^Test Case .*failed" "$log" | sort -u | sed 's/^/- /' | head -40
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit $status
