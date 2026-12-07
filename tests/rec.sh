#!/bin/sh
# The contract's recorder: it records nothing, and on SIGTERM leaves a short
# video and one key where tools/n3-rec leaves a take.
d=$1
echo $$ > "$d/pid"
trap 'cp "$(dirname "$0")/../www/design-take/screen.mp4" "$d/screen.mp4"; printf "%s\n" "{\"take\":{\"started\":0}}" "{\"t\":1000,\"type\":\"key\",\"down\":true,\"key\":\"j\",\"code\":38,\"mods\":[]}" > "$d/events.jsonl"; echo saved >> "$d/log"; exit 0' INT TERM
echo recording >> "$d/log"
while :; do sleep 0.1; done
