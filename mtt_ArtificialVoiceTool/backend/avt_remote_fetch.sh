#!/bin/sh
# Downloads a saved model (and the index) of a training on the remote PC, for
# the REAPER script to import (Train > Trainings > Import on a PC training).
# Writes the same status and results files as the other jobs.
#
#   sh avt_remote_fetch.sh STATUS RESULTS OUT_DIR NAME MODEL_FILE INDEX_FILE|- HOST PORT TOKEN_FILE

set -u
STATUS=$1 RESULTS=$2 OUT=$3 NAME=$4 MODEL=$5 INDEX=$6 HOST=$7 PORT=$8 TOKEN_FILE=$9
TOKEN=$(cat "$TOKEN_FILE") || exit 2
HDR="X-AVT-Token: $TOKEN"
BASE="http://$HOST:$PORT/trainings/$NAME"

status() { printf '%s\n' "$1" > "$STATUS.tmp" && mv "$STATUS.tmp" "$STATUS"; }
fail() {
  printf 'download failed: %s\n' "$*"
  printf 'err\t%s\n' "$*" > "$RESULTS"
  exit 1
}

status "0 1 downloading $MODEL"
curl -fsS -m 1800 -H "$HDR" -o "$OUT/$MODEL" "$BASE/$MODEL" || fail "cannot download $MODEL from $HOST"
LINES=$(printf 'ok\t%s' "$OUT/$MODEL")
if [ "$INDEX" != "-" ]; then
  status "0 1 downloading $INDEX"
  if curl -fsS -m 1800 -H "$HDR" -o "$OUT/$INDEX" "$BASE/$INDEX"; then
    LINES=$(printf '%s\nok\t%s' "$LINES" "$OUT/$INDEX")
  else
    rm -f "$OUT/$INDEX"
    LINES=$(printf '%s\nerr\tno index' "$LINES")
  fi
fi
printf '%s\n' "$LINES" > "$RESULTS"
status "1 1 downloaded"
exit 0
