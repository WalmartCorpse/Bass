# Test stubs

Fake system commands for bats. setup_bass_env puts this directory first in PATH.

Contract: each stub appends one line to `$BASS_TEST_LOG`: the command's
**basename** (not `$0`'s full path) followed by its arguments joined by single
spaces, e.g. `systemctl status x`. `assert_called "<cmd> <args>"` matches that
line exactly (whole line, fixed string).

If `fixtures/<name>` exists (or `$BASS_STUB_FIXTURES/<name>`), its contents are
printed on stdout. Stubs always exit 0.
