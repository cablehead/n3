# n3: the columns page of n2 on plain http-nu, its state in the xs store
# http-nu opens with --store. Run: http-nu --datastar --store ./store :3093 serve.nu
use http-nu/datastar *
use fold.nu

const DIR = path self .
let page = .mj compile ($DIR | path join page.html)
let cols = .mj compile ($DIR | path join cols.html)

# every frame so far, folded; then on each new frame, folded again
def board []: nothing -> record { .cat | reduce --fold (fold empty) {|f, b| $b | fold step $f } }
def draw [b: record]: nothing -> string {
  {tasks: ($b | fold open | each {|t| $t | update cards { each {|c| $c | insert html ($c.text | .md | get __html) } } })} | .mj render $cols
}
# the board once the store's history is read (xs.threshold), then again
# after each new frame
def live [each_board: closure] {
  .cat --follow | generate {|f, s = {b: {tasks: {} order: []} live: false}|
    if $f.topic == "xs.threshold" { return {out: $s.b next: ($s | update live true)} }
    let s = $s | update b {|x| $x.b | fold step $f }
    if $s.live { {out: $s.b next: $s} } else { {next: $s} }
  } | each $each_board
}
def body []: string -> record { let r = $in; if ($r | is-empty) { {} } else { $r | from json } }

{|req|
  let raw = $in | default "" | into string
  match [$req.method $req.path] {
    ["GET" "/"] => { {cols: (draw (board)) datastar: $DATASTAR_JS_PATH} | .mj render $page }
    ["GET" "/sse"] => {
      live {|b| draw $b | to datastar-patch-elements } | to sse
    }
    ["POST" "/request"] => {
      let s = $raw | from datastar-signals $req
      let text = $s.input? | default "" | str trim
      if $text != "" { .append n3.task --meta {text: $text} | ignore }
      {input: ""} | to datastar-patch-signals | to sse
    }
    ["GET" "/pending"] => {
      live {|b| {event: pending data: ($b | fold pending | to json -r)} } | to sse
    }
    ["GET" "/board.json"] => { board | fold open | to json }
    ["GET" $css] if ($css in ["/style.css" "/stellar.css" "/notes.css" "/brand.css"]) => { .static ($DIR | path join www) $req.path }
    _ => {
      let p = $req.path | parse -r '^/(?<what>respond|followup|answer|clear)/(?<id>\w+)$' | get 0?
      if $req.method != "POST" or $p == null { return ("not found" | metadata set { merge {'http.response': {status: 404}} }) }
      match $p.what {
        "respond" => {
          let b = $raw | body
          .append n3.card --meta {task: $p.id by: engine text: $b.text choices: ($b.choices? | default [])} | get id | {id: $in} | to json
        }
        "followup" => {
          let s = $raw | from datastar-signals $req
          let text = $s | get -o $"fu($p.id)" | default "" | str trim
          if $text != "" { .append n3.card --meta {task: $p.id by: you text: $text} | ignore }
          {$"fu($p.id)": ""} | to datastar-patch-signals | to sse
        }
        "answer" => {
          let pick = ($raw | from datastar-signals $req).pick? | default ""
          if $pick != "" { .append n3.answer --meta {card: $p.id answer: $pick} | ignore }
          ""
        }
        "clear" => { .append n3.clear --meta {task: $p.id} | ignore; "" }
      }
    }
  }
}
