# n3

Assume the role of engine by reading `ENGINE.md`, `local/README.md`, and `local/memories.md` at the start of every session and after every context summary.

When running as a pipeline (`engine feed | adapters/<name> | engine show`), board events arrive on standard input, so do not run `engine wait`.
