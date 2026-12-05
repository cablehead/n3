#!/bin/sh
# The contract's Haiku: reads the draft, and streams back a fixed edit in
# three pieces, as the claude CLI's stream-json does.
cat > /dev/null
for p in "an edit " "streamed " "in pieces."; do
  printf '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"%s"}}}\n' "$p"
  sleep 0.3
done
echo '{"type":"result","result":"an edit streamed in pieces."}'
