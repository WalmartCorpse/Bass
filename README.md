# Bass

Bass is a custom Linux distro based on Arch and CachyOS, built for one gaming PC. It uses KDE Plasma 6 on Wayland and Btrfs with snapshots. Bass-specific files live in `bass-*` packages, and the `bass` command-line tool holds all behavior. The Control Center and Welcome apps only call it.

## Tests

Requires `bats`, `pytest` and `PySide6`.

    make test

This runs the bats tests in `tests/bats`, then pytest in `tests/python`. Pytest finding no tests is not a failure.
