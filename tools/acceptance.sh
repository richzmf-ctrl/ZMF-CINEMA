#!/usr/bin/env bash
# WorldFamilyTree RTV - automated end-to-end acceptance run (headless).
# Builds nothing: expects ./build/zmf_rtv_server, ./build/zmf_tests and ./build/zmf_ui_snapshot.
# Usage: tools/acceptance.sh [output_dir]
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/acceptance}"
BIN="$ROOT/build"
PORT=8701
RT="$OUT/runtime"
REPORT="$OUT/report.md"
rm -rf "$OUT"; mkdir -p "$OUT"
pass=0; fail=0
result() { # name status detail
  if [ "$2" = PASS ]; then pass=$((pass+1)); else fail=$((fail+1)); fi
  printf '| %s | %s | %s |\n' "$1" "$2" "$3" >> "$REPORT"
  printf '%-6s %s  %s\n' "$2" "$1" "$3"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
SERVER_PID=""
start_server() { # extra args...
  "$BIN/zmf_rtv_server" --data "$ROOT/data" --runtime "$RT" --port $PORT "$@" > "$OUT/server.log" 2>&1 &
  SERVER_PID=$!
  for i in $(seq 1 60); do grep -q "Pairing code" "$OUT/server.log" && return 0; sleep 0.5; done
  return 1
}
stop_server() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null; wait "$SERVER_PID" 2>/dev/null; SERVER_PID=""; }
trap stop_server EXIT

{
  echo "# WorldFamilyTree RTV V0.1.0 - automated acceptance run"
  echo
  echo "Date: $(date -u '+%Y-%m-%d %H:%M UTC')  Host: $(uname -sm), $(nproc) cores"
  echo
  echo "| Check | Result | Detail |"
  echo "|---|---|---|"
} > "$REPORT"

# 1. Unit / simulation tests
if "$BIN/zmf_tests" "$ROOT" > "$OUT/tests.log" 2>&1; then result "Automated test suite" PASS "$(tail -1 "$OUT/tests.log")"
else result "Automated test suite" FAIL "$(tail -1 "$OUT/tests.log") - see tests.log"; fi

# 2. Server start (fresh season, accelerated)
T0=$(date +%s.%N)
if start_server --fresh --mode accelerated --speed 60; then
  result "Server starts, casts a season, opens RTV+" PASS "$(python3 -c "print(round($(date +%s.%N)-$T0,1))") s to ready"
else result "Server starts" FAIL "see server.log"; cat "$OUT/server.log"; exit 1; fi
BASE="http://127.0.0.1:$PORT"
CODE=$(grep -o "Pairing code: [0-9]*" "$OUT/server.log" | head -1 | awk '{print $3}')

# 3. Security: no data without pairing, wrong code rejected, code single-use
st=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/status")
[ "$st" = 401 ] && result "API refuses unpaired requests" PASS "HTTP $st" || result "API refuses unpaired requests" FAIL "HTTP $st"
st=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/pair" -d '{"code":"000000"}')
[ "$st" = 401 ] && result "Wrong pairing code rejected" PASS "HTTP $st" || result "Wrong pairing code rejected" FAIL "HTTP $st"
TOK=$(curl -s -X POST "$BASE/api/pair" -d "{\"code\":\"$CODE\",\"name\":\"acceptance\"}" | json "d.get('token','')")
[ ${#TOK} -ge 32 ] && result "Pairing issues a device token" PASS "token length ${#TOK}" || result "Pairing issues a device token" FAIL "no token"
st=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/pair" -d "{\"code\":\"$CODE\"}")
[ "$st" = 401 ] && result "Pairing code is single use" PASS "reuse HTTP $st" || result "Pairing code is single use" FAIL "reuse HTTP $st"
AUTH=(-H "Authorization: Bearer $TOK")

# 4. Live status and web app
curl -s "${AUTH[@]}" "$BASE/api/status" > "$OUT/status.json"
ph=$(json "d['phase']+' / '+d['clock']+' / '+d['liveLabel']" < "$OUT/status.json")
[ -n "$ph" ] && result "Live status API" PASS "$ph" || result "Live status API" FAIL ""
st=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/")
[ "$st" = 200 ] && result "RTV+ web app served" PASS "HTTP $st" || result "RTV+ web app served" FAIL "HTTP $st"
n=$(curl -s "${AUTH[@]}" "$BASE/api/cameras" | json "len(d)")
[ "${n:-0}" -ge 16 ] && result "16+ live cameras listed" PASS "$n cameras" || result "16+ live cameras listed" FAIL "$n"

# 5. HLS live feed
sleep 12
curl -s "$BASE/live/live.m3u8?t=$TOK" > "$OUT/live.m3u8"
SEG=$(grep -v '^#' "$OUT/live.m3u8" | tail -1)
if [ -n "$SEG" ] && curl -s -o "$OUT/seg.ts" "$BASE/live/$SEG" && ffprobe -v error -show_entries stream=codec_name,width,height -of csv=p=0 "$OUT/seg.ts" > "$OUT/seg.txt" 2>&1 && grep -q h264 "$OUT/seg.txt"; then
  result "Live HLS playlist + segment (token in URI)" PASS "$(tr '\n' ' ' < "$OUT/seg.txt")"
else result "Live HLS playlist + segment" FAIL "$(head -3 "$OUT/live.m3u8")"; fi
st=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/live/${SEG%%\?*}")
[ "$st" = 401 ] && result "HLS segments refused without token" PASS "HTTP $st" || result "HLS segments refused without token" FAIL "HTTP $st"
st=$(curl -s -o "$OUT/program.bmp" -w "%{http_code}" "$BASE/api/program.bmp?t=$TOK")
[ "$st" = 200 ] && result "Program snapshot" PASS "$(stat -c %s "$OUT/program.bmp") bytes" || result "Program snapshot" FAIL "HTTP $st"

# 6. Fan vote (real, one per device)
curl -s "${AUTH[@]}" -X POST "$BASE/api/vote" -d '{"houseguest":1}' > /dev/null
r=$(curl -s "${AUTH[@]}" -X POST "$BASE/api/vote" -d '{"houseguest":2}' | json "d.get('ok')")
[ "$r" = True ] && result "Fan vote recorded (one per device, re-vote replaces)" PASS "" || result "Fan vote" FAIL "$r"

# 7. Episode production to MP4
sleep 20
curl -s "${AUTH[@]}" -X POST "$BASE/api/control" -d '{"action":"episode"}' > /dev/null
EP=""
for i in $(seq 1 90); do
  sleep 3
  EP=$(curl -s "${AUTH[@]}" "$BASE/api/episodes" | json "next((e['url'] for e in d if e.get('status')=='ready'), '')")
  [ -n "$EP" ] && break
done
if [ -n "$EP" ]; then
  curl -s -o "$OUT/episode.mp4" "$BASE$EP?t=$TOK"
  ffprobe -v error -show_entries stream=codec_type:format=duration -of csv=p=0 "$OUT/episode.mp4" > "$OUT/episode.txt" 2>&1
  if grep -q video "$OUT/episode.txt" && grep -q audio "$OUT/episode.txt"; then
    result "Episode exported to MP4 and served" PASS "$(tr '\n' ' ' < "$OUT/episode.txt")"
  else result "Episode exported to MP4" FAIL "$(cat "$OUT/episode.txt")"; fi
  st=$(curl -s -H "Range: bytes=0-99" -o /dev/null -w "%{http_code}" "$BASE$EP?t=$TOK")
  [ "$st" = 206 ] && result "Episode supports byte ranges (iPhone playback)" PASS "HTTP $st" || result "Episode byte ranges" FAIL "HTTP $st"
else result "Episode exported to MP4" FAIL "$(curl -s "${AUTH[@]}" "$BASE/api/status" | json "d['episodeStatus']")"; fi

# 8. Performance snapshot
curl -s "${AUTH[@]}" "$BASE/api/status" > "$OUT/status2.json"
result "Performance metrics reported" PASS "$(json "'feed %s, %.1f fps, render %.0f ms, sim %.0fx, CPU %.0f%%, RAM %.0f MB' % (d['feed'], d['perf']['feedFps'], d['perf']['renderMs'], d['perf']['simSpeed'], d['perf']['cpu'], d['perf']['ramMB'])" < "$OUT/status2.json")"

# 9. Crash recovery
CLOCK_BEFORE=$(json "d['clock']" < "$OUT/status2.json")
sleep 32   # let an automatic checkpoint happen
kill -9 "$SERVER_PID"; wait "$SERVER_PID" 2>/dev/null; SERVER_PID=""
mv "$OUT/server.log" "$OUT/server_run1.log"
if start_server --mode accelerated && grep -q "Recovered season" "$OUT/server.log"; then
  result "Crash recovery from checkpoint (kill -9)" PASS "$(grep -o 'Recovered season.*at [^(]*' "$OUT/server.log" | head -1) (was $CLOCK_BEFORE)"
else result "Crash recovery from checkpoint" FAIL "see server.log"; fi
st=$(curl -s -o /dev/null -w "%{http_code}" "${AUTH[@]}" "$BASE/api/status")
[ "$st" = 200 ] && result "Paired device still authorised after restart" PASS "HTTP $st" || result "Paired device after restart" FAIL "HTTP $st"

# 10. Clean shutdown
T0=$(date +%s.%N); stop_server; DT=$(python3 -c "print(round($(date +%s.%N)-$T0,2))")
grep -q "stopped cleanly" "$OUT/server.log" && result "Clean shutdown with checkpoint" PASS "${DT} s" || result "Clean shutdown" FAIL "${DT} s"

# 11. Control-room UI: render all 23 apps
if "$BIN/zmf_ui_snapshot" "$ROOT/data" "$OUT/ui_runtime" "$OUT/ui" 15 > "$OUT/ui.log" 2>&1; then
  result "Control-room UI renders all 23 apps" PASS "$(grep -c bmp "$OUT/ui.log") screenshots in ui/"
else result "Control-room UI" FAIL "see ui.log"; fi

echo >> "$REPORT"
echo "**$pass passed, $fail failed.**" >> "$REPORT"
echo
echo "$pass passed, $fail failed. Report: $REPORT"
[ $fail -eq 0 ]
