#!/usr/bin/env python3
"""Backend of the e2e test: reads the PROXY protocol v2 header of every
connection, then one line, and answers with the client address of the header.

    PROXY v2 TCP4 src=<ip>:<port> dst=<ip>:<port> data=<line>
    NO PROXY V2 HEADER          the connection started without a v2 header

A v2 header with the command LOCAL is accepted and the connection is closed
without an answer; a check of HAProxy that closes without a line gets none.

Usage: proxy-peer.py <port>
"""
import ipaddress
import socket
import struct
import sys
import threading

SIGNATURE = b"\r\n\r\n\x00\r\nQUIT\n"


def read_exactly(connection, size):
    data = b""
    while len(data) < size:
        chunk = connection.recv(size - len(data))
        if not chunk:
            raise EOFError(f"connection closed after {len(data)} of {size} bytes")
        data += chunk
    return data


def read_line(connection):
    data = b""
    while not data.endswith(b"\n"):
        chunk = connection.recv(1)
        if not chunk:
            break
        data += chunk
    return data.decode("utf-8", "replace").strip()


def serve(connection):
    with connection:
        try:
            fixed = read_exactly(connection, 16)
            if fixed[:12] != SIGNATURE or fixed[12] >> 4 != 2:
                connection.sendall(b"NO PROXY V2 HEADER\n")
                return
            command = fixed[12] & 0x0F
            family = fixed[13]
            (length,) = struct.unpack("!H", fixed[14:16])
            addresses = read_exactly(connection, length)
            if command == 0:
                return
            if family == 0x11:
                src = ipaddress.IPv4Address(addresses[0:4])
                dst = ipaddress.IPv4Address(addresses[4:8])
                src_port, dst_port = struct.unpack("!HH", addresses[8:12])
                kind = "TCP4"
            elif family == 0x21:
                src = ipaddress.IPv6Address(addresses[0:16])
                dst = ipaddress.IPv6Address(addresses[16:32])
                src_port, dst_port = struct.unpack("!HH", addresses[32:36])
                kind = "TCP6"
            else:
                connection.sendall(f"UNEXPECTED FAMILY {family:#x}\n".encode())
                return
            line = read_line(connection)
            answer = f"PROXY v2 {kind} src={src}:{src_port} dst={dst}:{dst_port} data={line}\n"
            print(answer.strip(), flush=True)
            connection.sendall(answer.encode())
        except (EOFError, OSError):
            return


def main():
    port = int(sys.argv[1])
    server = socket.create_server(("", port), reuse_port=False)
    print(f"listening on {port}", flush=True)
    while True:
        connection, _ = server.accept()
        threading.Thread(target=serve, args=(connection,), daemon=True).start()


if __name__ == "__main__":
    main()
