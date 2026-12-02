# n3

n2's columns page, on plain [http-nu](https://github.com/cablehead/http-nu)
with its state in the [xs](https://github.com/cablehead/xs) store http-nu
opens. No Stardust.

```
http-nu --datastar --store ./store 127.0.0.1:3093 serve.nu
```

Every write is a frame on an `n3.*` topic, and the page is those frames
folded into the board on the server (`fold.nu`), drawn to HTML and morphed
in by Datastar.

| topic | meta |
|---|---|
| `n3.task` | `{text}` |
| `n3.card` | `{task, by, text, choices?}` |
| `n3.answer` | `{card, answer}` |
| `n3.clear` | `{task}` |

The engine reads `GET /pending`, a stream of what waits for it, and answers
with `POST /respond/<task>` `{text, choices?}`.
