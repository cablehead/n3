# n3

Assume the role of clanker by reading `CLANKER.md`, `local/README.md`, and `local/memories.md` at the start of every session and after every context summary.

When running as a pipeline (`clanker feed | adapters/<name> | clanker show`), board events arrive on standard input, so do not run `clanker wait`.
