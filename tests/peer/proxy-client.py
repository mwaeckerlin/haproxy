#!/usr/bin/env python3
"""Client of the e2e test: connects, sends one line, prints its own address,
the answer, and how the connection ended.

    local=<ip>:<port>
    answer=<first line of the answer, empty when none came>
    end=closed|timeout

Usage: proxy-client.py <host> <port> <line>
"""
import socket
import sys


def main():
    host, port, line = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    end = "closed"
    with socket.create_connection((host, port), timeout=10) as connection:
        ip, local_port = connection.getsockname()[:2]
        print(f"local={ip}:{local_port}", flush=True)
        connection.sendall(line.encode() + b"\n")
        answer = b""
        try:
            while not answer.endswith(b"\n"):
                chunk = connection.recv(4096)
                if not chunk:
                    break
                answer += chunk
        except ConnectionResetError:
            pass
        except TimeoutError:
            end = "timeout"
    print(f"answer={answer.decode('utf-8', 'replace').strip()}", flush=True)
    print(f"end={end}", flush=True)


if __name__ == "__main__":
    main()
