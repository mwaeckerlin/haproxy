#!/usr/bin/env python3
"""Prints every TCP port of <host> from <first> to <last> that accepts a
connection, one per line; a refused or unanswered port prints nothing.

Usage: open-ports.py <host> <first> <last>
"""
import socket
import sys
from concurrent.futures import ThreadPoolExecutor


def accepts(host, port):
    try:
        with socket.create_connection((host, port), timeout=2):
            return True
    except OSError:
        return False


def main():
    host, first, last = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    ports = range(first, last + 1)
    with ThreadPoolExecutor(max_workers=64) as pool:
        results = pool.map(lambda port: (port, accepts(host, port)), ports)
    for port, open_ in results:
        if open_:
            print(port)


if __name__ == "__main__":
    main()
