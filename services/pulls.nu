# The pulls service keeps a stack for each pull request the board follows, as
# GitHub changes it (pulls.nu). Its work is slow, git and gh, so it is a service
# and not an actor. serve.nu fills in N3_DIR.
use N3_DIR/pulls.nu
{run: {|| pulls follow }}
