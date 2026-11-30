#!/usr/bin/env python3
"""
Lightweight multi-export NBD server for PC-hosted Xperia kexec Android/Linux boot.
Serves image files (system.img, userdata.img, metadata.img, persist.img) over USB-NCM Ethernet (192.168.7.1:10809).
Protocol:
  1. Simple ASCII line handshake:
       Client -> "EXPORT <name>\n"
       Server -> "SIZE <bytes> <ro:0|1>\n"
  2. Standard Linux kernel NBD transmission phase (drivers/block/nbd.c):
       Request (28B BE):  0x25609513, type(u32), handle(8B), offset(u64), len(u32) [+ data]
       Reply   (16B BE):  0x67446698, error(u32), handle(8B) [+ data]
"""
import argparse
import os
import socket
import struct
import sys
import threading

NBD_REQUEST_MAGIC = 0x25609513
NBD_REPLY_MAGIC   = 0x67446698
NBD_CMD_READ      = 0
NBD_CMD_WRITE     = 1
NBD_CMD_DISC      = 2
NBD_CMD_FLUSH     = 3
NBD_CMD_TRIM      = 4

REQ_HDR = struct.Struct(">II8sQI")
REP_HDR = struct.Struct(">II8s")


def recv_exact(sock, n):
    buf = bytearray(n)
    mv = memoryview(buf)
    got = 0
    while got < n:
        r = sock.recv_into(mv[got:])
        if r == 0:
            raise EOFError("socket closed")
        got += r
    return bytes(buf)


class ExportFile:
    def __init__(self, name, path, readonly):
        self.name = name
        self.path = path
        self.readonly = readonly
        self.size = os.path.getsize(path)
        self.fd = open(path, "rb" if readonly else "r+b", buffering=0)
        self.lock = threading.Lock()

    def read_at(self, off, length):
        with self.lock:
            self.fd.seek(off)
            data = self.fd.read(length)
            if len(data) < length:
                data += b"\x00" * (length - len(data))
            return data

    def write_at(self, off, data):
        with self.lock:
            self.fd.seek(off)
            self.fd.write(data)

    def flush(self):
        with self.lock:
            self.fd.flush()
            os.fsync(self.fd.fileno())


def handle_client(conn, addr, exports):
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    try:
        conn.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024 * 1024)
        conn.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 1024 * 1024)
    except OSError:
        pass

    try:
        line = b""
        while not line.endswith(b"\n") and len(line) < 256:
            ch = conn.recv(1)
            if not ch:
                return
            line += ch
        parts = line.decode("ascii", errors="ignore").strip().split()
        if len(parts) != 2 or parts[0] != "EXPORT" or parts[1] not in exports:
            conn.sendall(b"ERR unknown export\n")
            print(f"[-] {addr}: rejected handshake {parts!r}", flush=True)
            return

        exp = exports[parts[1]]
        ro_flag = 1 if exp.readonly else 0
        conn.sendall(f"SIZE {exp.size} {ro_flag}\n".encode("ascii"))
        print(f"[+] {addr}: attached '{exp.name}' ({exp.size // (1024*1024)} MiB, ro={ro_flag})", flush=True)

        reads = writes = 0
        while True:
            hdr = recv_exact(conn, REQ_HDR.size)
            magic, raw_type, handle, offset, length = REQ_HDR.unpack(hdr)
            if magic != NBD_REQUEST_MAGIC:
                print(f"[-] {exp.name}: bad magic 0x{magic:08x}", flush=True)
                break
            cmd = raw_type & 0xffff

            if cmd == NBD_CMD_READ:
                if offset + length > exp.size:
                    conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 22, handle))
                else:
                    data = exp.read_at(offset, length)
                    conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 0, handle) + data)
                    reads += 1
            elif cmd == NBD_CMD_WRITE:
                data = recv_exact(conn, length)
                if exp.readonly:
                    conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 30, handle))  # EROFS
                elif offset + length > exp.size:
                    conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 28, handle))  # ENOSPC
                else:
                    exp.write_at(offset, data)
                    conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 0, handle))
                    writes += 1
            elif cmd == NBD_CMD_FLUSH:
                if not exp.readonly:
                    exp.flush()
                conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 0, handle))
            elif cmd == NBD_CMD_TRIM:
                conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 0, handle))
            elif cmd == NBD_CMD_DISC:
                print(f"[*] {exp.name}: clean disconnect (reads={reads}, writes={writes})", flush=True)
                break
            else:
                conn.sendall(REP_HDR.pack(NBD_REPLY_MAGIC, 22, handle))
    except EOFError:
        print(f"[*] {addr}: client disconnected", flush=True)
    except Exception as e:
        print(f"[-] {addr}: error {e}", flush=True)
    finally:
        conn.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bind", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=10809)
    ap.add_argument("--dir", default=".")
    args = ap.parse_args()

    spec = [
        ("system",     os.path.join(args.dir, "system.img"),     True),
        ("system_ext", os.path.join(args.dir, "system_ext.img"), True),
        ("product",    os.path.join(args.dir, "product.img"),    True),
        ("userdata",   os.path.join(args.dir, "userdata.img"),   False),
        ("metadata",   os.path.join(args.dir, "metadata.img"),   False),
        ("persist",    os.path.join(args.dir, "persist.img"),    False),
    ]
    exports = {}
    for name, path, ro in spec:
        if os.path.exists(path):
            exports[name] = ExportFile(name, path, ro)
            print(f"[*] Export '{name}' -> {path} ({exports[name].size // (1024*1024)} MiB, ro={int(ro)})", flush=True)
        else:
            print(f"[!] Export '{name}' skipped (missing {path})", flush=True)

    if not exports:
        print("[-] No export images found!", file=sys.stderr)
        sys.exit(1)

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((args.bind, args.port))
    srv.listen(16)
    print(f"[+] Xperia NBD Server listening on {args.bind}:{args.port}", flush=True)

    try:
        while True:
            conn, addr = srv.accept()
            t = threading.Thread(target=handle_client, args=(conn, addr, exports), daemon=True)
            t.start()
    except KeyboardInterrupt:
        print("\n[*] Shutting down NBD server...")
        for e in exports.values():
            if not e.readonly:
                e.flush()
            e.fd.close()


if __name__ == "__main__":
    main()
