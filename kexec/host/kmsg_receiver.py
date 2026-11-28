#!/usr/bin/env python3
"""Simple TCP live /dev/kmsg receiver for Xperia kexec debugging."""
import socket, sys, time

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 10810
OUT = sys.argv[2] if len(sys.argv) > 2 else "live_kmsg_capture.log"

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", PORT))
srv.listen(4)
print(f"[+] kmsg_receiver listening on 0.0.0.0:{PORT} -> {OUT}", flush=True)

with open(OUT, "ab", buffering=0) as f:
    while True:
        conn, addr = srv.accept()
        hdr = f"\n=== KMSG STREAM CONNECTED FROM {addr} AT {time.strftime('%Y-%m-%d %H:%M:%S')} ===\n".encode()
        f.write(hdr)
        print(hdr.decode().strip(), flush=True)
        try:
            while True:
                data = conn.recv(4096)
                if not data:
                    break
                f.write(data)
        except Exception as e:
            msg = f"\n=== KMSG STREAM ERR {addr}: {e} ===\n".encode()
            f.write(msg)
            print(msg.decode().strip(), flush=True)
        finally:
            conn.close()
            print(f"[-] KMSG stream closed {addr}", flush=True)
