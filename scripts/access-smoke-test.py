#!/usr/bin/env python3
"""Nonmutating installed helper checks. Never unlocks or reads production app content."""
import json
import os
import socket
import stat
import subprocess
from pathlib import Path

home = Path.home()
socket_path = home / "Library/Application Support/LatchAgentsAccess/access.sock"
status = subprocess.check_output([str(home / ".local/bin/latchctl"), "status"], text=True)
assert "com.apple.MobileSMS: locked" in status.splitlines(), "Messages must already be locked; refusing smoke checks"
assert stat.S_IMODE(socket_path.stat().st_mode) == 0o600
assert stat.S_IMODE(socket_path.parent.stat().st_mode) == 0o700
assert socket_path.stat().st_uid == os.getuid()


def call(payload):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(8)
        connection.connect(str(socket_path))
        connection.sendall(payload + b"\n")
        result = b""
        for _ in range(17):
            part = connection.recv(4096)
            assert part, "Missing response"
            result += part
            if b"\n" in result:
                return json.loads(result.split(b"\n", 1)[0])
        raise AssertionError("Response exceeded bound")


count = 0
for action, extra in [("inspect", {}), ("structure", {}), ("focus", {}),
                      ("search", {"path": [0], "value": "test"}), ("select", {"path": [0]})]:
    response = call(json.dumps({"action": action, "app": "com.apple.MobileSMS", **extra}).encode())
    assert response["ok"] is False, action
    assert not response.get("nodes"), "Locked operation returned content"
    assert "Latch for Agents" in response["message"], "Did not reach the Latch for Agents gate"
    count += 1

for payload in [b"not-json", b'{}', b'{"action":"unlock","app":"com.apple.MobileSMS"}',
                b'{"action":"inspect","app":"com.apple.Photos"}',
                b'{"action":"inspect","app":"com.apple.MobileSMS","path":[-1]}',
                b'{"action":"search","app":"com.apple.MobileSMS","path":[0],"value":"\\n"}',
                b'x' * 4200]:
    response = call(payload)
    assert response["ok"] is False
    assert not response.get("nodes")
    count += 1

response = call(b'{"action":"permissions"}')
assert response["ok"] is True
assert not response.get("nodes")
count += 1
print(f"{count} helper smoke checks passed. No unlock, app content read, or permission change performed.")
