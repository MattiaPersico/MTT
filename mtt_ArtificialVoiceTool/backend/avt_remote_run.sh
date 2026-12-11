#!/bin/sh
# Client side of a remote job (generation, conversion) on the remote engine
# (avt_server.py, /run): sends job.json and its input files, follows the job,
# fetches the files it made into DEST and writes the results file the REAPER
# script reads (same format as avt_worker.py's, with local paths).
#
#   sh avt_remote_run.sh STATUS RESULTS DEST JOB_JSON FILE_LIST HOSTS PORT TOKEN_FILE
#
# JOB_JSON: {"steps": [...]} with bare file names. FILE_LIST: one input file per
# line (absolute paths), sent with it. HOSTS: comma-separated, tried in order.
# SIGTERM (Cancel in the script) also cancels the job on the PC. A file "pause"
# in the job folder pauses it: the PC stops after the line in progress, the lines
# made come back and this exits 75.

set -u
STATUS=$1 RESULTS=$2 DEST=$3 JOB_JSON=$4 FILE_LIST=$5 HOSTS=$6 PORT=$7 TOKEN_FILE=$8
TOKEN=$(cat "$TOKEN_FILE") || exit 2
HDR="X-AVT-Token: $TOKEN"
WORK=$(dirname "$JOB_JSON")
JOBDIR=$WORK
ZIP="$WORK/upload.zip"
OUTZIP="$WORK/outputs.zip"
CHUNK="$WORK/log.chunk"
LOST_LIMIT_S=900

say() { printf '%s\n' "$*"; }
status() { printf '%s\n' "$1" > "$STATUS.tmp" && mv "$STATUS.tmp" "$STATUS"; }
cleanup() { rm -f "$ZIP" "$OUTZIP" "$CHUNK" "$WORK/job.json" "$WORK/results.remote"; }
fail() {
  say "REMOTE JOB FAILED: $*"
  printf 'err\t%s\n' "$*" > "$RESULTS"
  cleanup
  exit 1
}

JOB=""
BASE=""
# shellcheck disable=SC2329 # called by the trap below
on_term() {
  [ -n "$JOB" ] && curl -fsS -m 5 -X POST -H "$HDR" "$BASE/job/$JOB/cancel" > /dev/null 2>&1
  cleanup
  exit 143
}
trap on_term TERM INT

for h in $(printf '%s' "$HOSTS" | tr ',' ' '); do
  if curl -fsS -m 4 -H "$HDR" "http://$h:$PORT/status" > /dev/null 2>&1; then
    BASE="http://$h:$PORT"
    break
  fi
  say "$h:$PORT does not answer"
done
[ -n "$BASE" ] || fail "the remote PC does not answer any more: run again to work locally"
say "remote engine: $BASE"

status "0 1 sending the job"
rm -f "$ZIP"
cp "$JOB_JSON" "$WORK/job.json" || fail "cannot read $JOB_JSON"
zip -q -j "$ZIP" "$WORK/job.json" || fail "cannot pack the job"
if [ -s "$FILE_LIST" ]; then
  # One path per line; paths may hold spaces.
  while IFS= read -r f; do
    [ -n "$f" ] && { zip -q -j "$ZIP" "$f" || fail "cannot pack $f"; }
  done < "$FILE_LIST"
fi
ANSWER="$WORK/answer.txt"
CODE=$(curl -sS -o "$ANSWER" -w '%{http_code}' -H "$HDR" -H "Content-Type: application/zip" \
  --data-binary @"$ZIP" "$BASE/run") || { rm -f "$ANSWER"; fail "cannot send the job"; }
REPLY=$(cat "$ANSWER" 2> /dev/null)
rm -f "$ANSWER" "$ZIP"
[ "$CODE" = "200" ] || fail "the PC refused the job ($CODE): $REPLY"
JOB=$REPLY
say "remote job $JOB"

LOGPOS=0
LAST_OK=$(date +%s)
PAUSE_SENT=
PAUSED=
while :; do
  sleep 2 &
  wait $!
  # Pause: the script writes "pause" in this job's folder; the PC stops after the line in progress.
  if [ -f "$JOBDIR/pause" ] && [ -z "$PAUSE_SENT" ]; then
    curl -fsS -m 15 -X POST -H "$HDR" "$BASE/job/$JOB/pause" > /dev/null 2>&1 && PAUSE_SENT=1
  fi
  if STATE=$(curl -fsS -m 15 -H "$HDR" "$BASE/job/$JOB/state" 2> /dev/null); then
    LAST_OK=$(date +%s)
    ST=$(curl -fsS -m 15 -H "$HDR" "$BASE/job/$JOB/status" 2> /dev/null) && status "$ST"
    if curl -fsS -m 30 -H "$HDR" -o "$CHUNK" "$BASE/job/$JOB/log?from=$LOGPOS" 2> /dev/null; then
      cat "$CHUNK"
      LOGPOS=$(( LOGPOS + $(wc -c < "$CHUNK") ))
    fi
    case "$STATE" in
      running) ;;
      done) break ;;
      paused) PAUSED=1; break ;;
      *) fail "remote: $STATE" ;;
    esac
  elif [ $(( $(date +%s) - LAST_OK )) -gt $LOST_LIMIT_S ]; then
    fail "lost contact with the PC for 15 minutes"
  fi
done

status "1 1 fetching the results"
curl -fsS -H "$HDR" -o "$WORK/results.remote" "$BASE/job/$JOB/results" || fail "cannot read the results"
curl -fsS -H "$HDR" -o "$OUTZIP" "$BASE/job/$JOB/outputs" || fail "cannot download the results"
mkdir -p "$DEST"
# An empty zip (22 bytes: paused before any line was made) is not an error.
if [ "$(wc -c < "$OUTZIP")" -gt 22 ]; then
  unzip -o -q -j "$OUTZIP" -d "$DEST" || fail "cannot unpack the results"
fi
# File names -> local paths; error lines as they are.
: > "$RESULTS.tmp"
while IFS= read -r line; do
  case "$line" in
    "ok	"*) printf 'ok\t%s/%s\n' "$DEST" "${line#ok	}" >> "$RESULTS.tmp" ;;
    *) printf '%s\n' "$line" >> "$RESULTS.tmp" ;;
  esac
done < "$WORK/results.remote"
mv "$RESULTS.tmp" "$RESULTS"
cleanup
say "results downloaded"
if [ -n "$PAUSED" ]; then
  rm -f "$JOBDIR/pause"
  exit 75
fi
exit 0
