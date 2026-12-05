# The proofread action (n3 #1414), on gpt2099's pattern: a draft goes in as
# a proofread.call frame; Haiku lightly copy-edits it through the claude
# CLI, and each piece of the edit is appended as an ephemeral proofread.recv
# frame, {call, text}, as Haiku writes it; the whole edit is kept as the
# proofread.turn frame, {text}. serve.nu fills in HAIKU, the command to run.
{
  run: {|frame|
    let draft = if $frame.hash == null { "" } else { .cas $frame.hash }
    let guide = "Lightly copy-edit the text you are given. Fix spelling, grammar and punctuation, and keep the writer's words, voice and lowercase style. Where the text lists steps, cases or rules, lay them out as Markdown bullets; leave plain prose as prose. Change as little else as possible. Reply with the edited text only."
    let events = $draft | ^HAIKU -p --model haiku --output-format stream-json --include-partial-messages --verbose --system-prompt $guide
      | lines
      | each {|l| try { $l | from json } catch { null } }
      | compact
      | each {|e|
          let d = $e | get -o event.delta | default {}
          if $e.type == "stream_event" and ($d | get -o type) == "text_delta" {
            .append proofread.recv --ttl ephemeral --meta {call: $frame.id, text: $d.text} | ignore
          }
          $e
        }
    {text: ($events | where type == "result" | get 0?.result | default "")}
  }
  return_options: {suffix: ".turn"}
}
