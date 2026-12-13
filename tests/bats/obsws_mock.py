#!/usr/bin/env python3
"""Mock OBS websocket (v5) for tests: obsws_mock.py <port> <password> <logfile> [fail]
Serves one client: handshake, Hello with auth, checks the Identify hash,
answers one request (logs its requestType)."""
import base64, hashlib, json, os, socket, struct, sys

port, pw, log = int(sys.argv[1]), sys.argv[2], sys.argv[3]
fail = len(sys.argv) > 4

def rx(c):
    h = c.recv(2); n = h[1] & 0x7F
    if n == 126: n = struct.unpack(">H", c.recv(2))[0]
    mask = c.recv(4); data = b""
    while len(data) < n: data += c.recv(n - len(data))
    return json.loads(bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

def tx(c, obj):
    d = json.dumps(obj).encode()
    c.sendall(bytes([0x81, len(d)]) + d if len(d) < 126 else bytes([0x81, 126]) + struct.pack(">H", len(d)) + d)

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(1)
open(log + ".ready", "w").close()
c, _ = s.accept()
req = b""
while b"\r\n\r\n" not in req: req += c.recv(1024)
key = [l.split(b": ")[1] for l in req.split(b"\r\n") if l.lower().startswith(b"sec-websocket-key")][0]
acc = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
salt, chal = "c2FsdA==", "Y2hhbA=="
hello = json.dumps({"op": 0, "d": {"rpcVersion": 1, "authentication": {"salt": salt, "challenge": chal}}}).encode()
# Hello in the same packet as the handshake answer, as real OBS often does
c.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
          + acc + b"\r\n\r\n" + bytes([0x81, len(hello)]) + hello)
ident = rx(c)
secret = base64.b64encode(hashlib.sha256((pw + salt).encode()).digest()).decode()
want = base64.b64encode(hashlib.sha256((secret + chal).encode()).digest()).decode()
if ident["d"].get("authentication") != want:
    open(log, "a").write("bad-auth\n"); c.close(); sys.exit(0)
tx(c, {"op": 2, "d": {"negotiatedRpcVersion": 1}})
r = rx(c)
open(log, "a").write(r["d"]["requestType"] + "\n")
tx(c, {"op": 7, "d": {"requestType": r["d"]["requestType"], "requestId": r["d"]["requestId"],
                      "requestStatus": {"result": not fail, "code": 501 if fail else 100,
                                        "comment": "replay buffer not active" if fail else None}}})
c.close()
