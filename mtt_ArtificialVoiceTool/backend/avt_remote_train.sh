#!/bin/sh
# Client side of a remote RVC training (macOS / Linux): sends the dataset to the
# remote engine (avt_server.py on the PC), follows the training and fetches the
# trained voice. It writes the same status and results files as a local
# training (avt_worker.py "train"), so the REAPER script treats both alike.
#
#   sh avt_remote_train.sh DATASET_DIR STATUS RESULTS OUT_DIR NAME QUERY HOSTS PORT TOKEN_FILE
#
# HOSTS: comma-separated addresses tried in order (home network first, then the
# WireGuard address). QUERY: the training settings as a URL query string.
# DATASET_DIR "-": no dataset (mode=continue: the training goes on with its own).
# SIGTERM (Cancel in the script) also cancels the training on the PC.

set -u
DS=$1 STATUS=$2 RESULTS=$3 OUT=$4 NAME=$5 QUERY=$6 HOSTS=$7 PORT=$8 TOKEN_FILE=$9
TOKEN=$(cat "$TOKEN_FILE") || exit 2
HDR="X-AVT-Token: $TOKEN"
LOST_LIMIT_S=3600 # the PC unreachable this long: give up (its training goes on)

say() { printf '%s\n' "$*"; }
status() { printf '%s\n' "$1" > "$STATUS.tmp" && mv "$STATUS.tmp" "$STATUS"; }
fail() {
  say "REMOTE TRAINING FAILED: $*"
  printf 'err\t%s\n' "$*" > "$RESULTS"
  exit 1
}

JOB=""
# Cancel here = cancel there (once the PC has the job). A cancel during the
# upload takes effect when the upload command returns.
# shellcheck disable=SC2329 # called by the trap below
on_term() {
  [ -n "$JOB" ] && curl -fsS -m 5 -X POST -H "$HDR" "$BASE/job/$JOB/cancel" > /dev/null 2>&1
  rm -f "$OUT/dataset.zip" "$OUT/log.chunk"
  exit 143
}
trap on_term TERM INT

BASE=""
for h in $(printf '%s' "$HOSTS" | tr ',' ' '); do
  if curl -fsS -m 4 -H "$HDR" "http://$h:$PORT/status" > /dev/null 2>&1; then
    BASE="http://$h:$PORT"
    break
  fi
  say "$h:$PORT does not answer"
done
[ -n "$BASE" ] || fail "the remote PC does not answer (is it on, the setup done, the VPN up away from home?)"
say "remote engine: $BASE"

ZIP="$OUT/dataset.zip"
rm -f "$ZIP"
if [ "$DS" = "-" ]; then
  : > "$ZIP"
  status "0 1 asking the PC to continue the training"
else
  status "0 1 compressing the dataset"
  zip -q -j "$ZIP" "$DS"/*.wav || fail "cannot compress the dataset"
  MB=$(( $(wc -c < "$ZIP") / 1048576 ))
  status "0 1 uploading the dataset ($MB MB)"
fi
ANSWER="$OUT/answer.txt"
CODE=$(curl -sS -o "$ANSWER" -w '%{http_code}' -H "$HDR" -H "Content-Type: application/zip" \
  --data-binary @"$ZIP" "$BASE/train?$QUERY") || { rm -f "$ZIP" "$ANSWER"; fail "cannot send the dataset"; }
REPLY=$(cat "$ANSWER" 2> /dev/null)
rm -f "$ZIP" "$ANSWER"
[ "$CODE" = "200" ] || fail "the PC refused the training ($CODE): $REPLY"
JOB=$REPLY
say "remote job $JOB"

CHUNK="$OUT/log.chunk"
LOGPOS=0
PAUSE_SENT=
LAST_OK=$(date +%s)
while :; do
  sleep 3 &
  wait $!
  # Pause: the script writes OUT/pause; the PC stops at the next checkpoint.
  if [ -f "$OUT/pause" ] && [ -z "$PAUSE_SENT" ]; then
    curl -fsS -m 15 -X POST -H "$HDR" "$BASE/job/$JOB/pause" > /dev/null 2>&1 && PAUSE_SENT=1
  fi
  if STATE=$(curl -fsS -m 15 -H "$HDR" "$BASE/job/$JOB/state" 2> /dev/null); then
    LAST_OK=$(date +%s)
    ST=$(curl -fsS -m 15 -H "$HDR" "$BASE/job/$JOB/status" 2> /dev/null) && status "$ST"
    # The remote log, appended to this job's log.
    if curl -fsS -m 30 -H "$HDR" -o "$CHUNK" "$BASE/job/$JOB/log?from=$LOGPOS" 2> /dev/null; then
      cat "$CHUNK"
      LOGPOS=$(( LOGPOS + $(wc -c < "$CHUNK") ))
    fi
    case "$STATE" in
      running) ;;
      done) break ;;
      paused*)
        rm -f "$CHUNK" "$OUT/pause"
        printf 'paused\t%s\n' "${STATE#paused }" > "$RESULTS"
        status "0 1 paused at epoch ${STATE#paused }"
        exit 75 ;;
      *) rm -f "$CHUNK"; fail "remote: $STATE" ;;
    esac
  elif [ $(( $(date +%s) - LAST_OK )) -gt $LOST_LIMIT_S ]; then
    rm -f "$CHUNK"
    fail "lost contact with the PC for an hour (its training goes on there, in Applio's logs folder)"
  fi
done
rm -f "$CHUNK"

status "1 1 downloading the trained voice"
MODEL="$OUT/$NAME.pth"
INDEX="$OUT/$NAME.index"
curl -fsS -H "$HDR" -o "$MODEL" "$BASE/job/$JOB/model" || fail "cannot download the model"
if curl -fsS -H "$HDR" -o "$INDEX" "$BASE/job/$JOB/index" 2> /dev/null; then
  printf 'ok\t%s\nok\t%s\n' "$MODEL" "$INDEX" > "$RESULTS"
else
  rm -f "$INDEX"
  printf 'ok\t%s\nerr\tno index was built\n' "$MODEL" > "$RESULTS"
fi
say "trained voice downloaded"
exit 0
