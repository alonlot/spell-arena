#!/usr/bin/env python3
"""A small UDP proxy that adds network delay, for testing network play on one computer.

    python3 tools/udp_lag.py --listen 7778 --to 7777 --delay 60 --jitter 10 --loss 0
    godot --headless --path . -- --host coop --mptest host
    godot --headless --path . -- --join 127.0.0.1 --port 7778 --mptest client

Each packet waits delay +- jitter milliseconds in each direction (so the round trip is
about twice the delay). --loss drops that percent of packets. One client at a time.
"""
import argparse
import heapq
import random
import select
import socket
import time

ap = argparse.ArgumentParser()
ap.add_argument("--listen", type=int, default=7778)
ap.add_argument("--to", type=int, default=7777)
ap.add_argument("--host", default="127.0.0.1")
ap.add_argument("--delay", type=float, default=60.0)
ap.add_argument("--jitter", type=float, default=10.0)
ap.add_argument("--loss", type=float, default=0.0)
ap.add_argument("--seconds", type=float, default=600.0)
a = ap.parse_args()

front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
front.bind(("127.0.0.1", a.listen))
back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
back.bind(("127.0.0.1", 0))
server = (a.host, a.to)
client = None
queue = []  # (due time, seq, socket, data, address)
seq = 0
end = time.time() + a.seconds
sent = [0, 0]


def later(sock, data, addr):
    global seq
    if random.random() * 100.0 < a.loss:
        return
    d = max(0.0, a.delay + random.uniform(-a.jitter, a.jitter)) / 1000.0
    seq += 1
    heapq.heappush(queue, (time.time() + d, seq, sock, data, addr))


while time.time() < end:
    wait = 0.05
    if queue:
        wait = max(0.0, min(wait, queue[0][0] - time.time()))
    r, _, _ = select.select([front, back], [], [], wait)
    for s in r:
        data, addr = s.recvfrom(65536)
        if s is front:
            client = addr
            later(back, data, server)
            sent[0] += 1
        elif client:
            later(front, data, client)
            sent[1] += 1
    now = time.time()
    while queue and queue[0][0] <= now:
        _, _, sock, data, addr = heapq.heappop(queue)
        sock.sendto(data, addr)
print("udp_lag: %d packets to the host, %d back" % (sent[0], sent[1]))
