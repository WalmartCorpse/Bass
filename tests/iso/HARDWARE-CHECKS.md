# Hardware checks that no VM can do

- Network (Task 10): on the owner's PC, with the cable plugged in, `bass net status` must show `eee: false` (JSON `"eee":false`) and `speed_ok: true` at 1000 Mb/s or more. If EEE is on, `ethtool --show-eee <iface>` and the NetworkManager dispatcher output in `journalctl -u NetworkManager-dispatcher` show why.
- Network (Task 10): `ls -l /etc/resolv.conf` points at `/run/systemd/resolve/stub-resolv.conf` and `resolvectl status` shows the Cloudflare/Quad9 servers.
