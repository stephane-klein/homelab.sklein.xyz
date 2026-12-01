#!/usr/bin/env bash
set -euo pipefail

# Wake-on-LAN has to be sent from the LAN: incus-server1 is on 192.168.1.0/24
# and the containers sit behind the incusbr0 NAT, so a broadcast from a
# container would never reach the TV.
HOST="incus-server1.homelab.stephane-klein.info"
MAC="f0704fd35dad"

echo "=== Waking the Samsung Frame from incus-server1 ==="

ssh -o BatchMode=yes "stephane@${HOST}" python3 - <<PY
import socket

mac = bytes.fromhex("${MAC}")
packet = b"\xff" * 6 + mac * 16
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
for _ in range(4):
    for port in (7, 9):
        sock.sendto(packet, ("192.168.1.255", port))
print("magic packets sent")
PY
