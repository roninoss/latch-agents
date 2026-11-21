#!/usr/bin/env python3
"""Non-destructive IPC smoke checks. Does not authenticate, open apps, or change settings."""
import json
import os
from pathlib import Path
import socket
import stat
import subprocess

support = Path.home() / 'Library/Application Support/LatchAgents'
path = support / 'control.sock'
cli = Path.home() / '.local/bin/latchctl'
assert stat.S_IMODE(support.stat().st_mode) == 0o700
assert stat.S_IMODE(path.stat().st_mode) == 0o600
assert path.stat().st_uid == os.getuid()


def exchange(data):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(8)
        client.connect(str(path))
        client.sendall(data)
        result = b''
        while b'\n' not in result:
            chunk = client.recv(4096)
            assert chunk, 'Socket closed without response'
            result += chunk
        return json.loads(result.split(b'\n', 1)[0])


reply = exchange(b'{"action":"status"}\n')
assert isinstance(reply['ok'], bool)
assert isinstance(reply['message'], str)
assert exchange(b'{not valid json}\n')['ok'] is False
assert exchange(b'x' * 17000 + b'\n')['ok'] is False
assert exchange(b'{"action":"change-settings"}\n')['ok'] is False
# Verify malformed requests do not break subsequent legitimate requests.
assert exchange(b'{"action":"status"}\n') == reply
for args in [
    ['unlock'],
    ['status', 'unexpected'],
    ['unlock', 'com.apple.iChat', '--seconds', '301'],
    ['unlock', 'com.apple.iChat', '--token', 'not-a-real-secret'],
    ['unlock', 'com.apple.iChat', '--token-stdin', '--passcode-stdin'],
]:
    result = subprocess.run([str(cli)] + args, capture_output=True, timeout=5)
    assert result.returncode != 0, args
print('Socket permissions, framing, malformed input, request limits, unknown actions, CLI validation, and continued responsiveness: PASS')
print('Current state:', reply['message'])
