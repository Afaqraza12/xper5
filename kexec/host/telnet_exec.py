import socket, sys, time

host = sys.argv[1] if len(sys.argv) > 1 else "192.168.7.2"
port = int(sys.argv[2]) if len(sys.argv) > 2 else 2323
cmd = sys.argv[3] if len(sys.argv) > 3 else "id"
timeout = float(sys.argv[4]) if len(sys.argv) > 4 else 8.0

s = socket.create_connection((host, port), timeout=5)
s.settimeout(0.5)
time.sleep(0.25)
try:
    s.recv(4096)
except Exception:
    pass

marker = "__TDONE_9876__"
payload = cmd.rstrip("\n") + f"\necho {marker}\n"
s.sendall(payload.encode("utf-8"))

buf = b""
t0 = time.time()
while time.time() - t0 < timeout:
    try:
        chunk = s.recv(4096)
        if not chunk:
            break
        buf += chunk
        if marker.encode() in buf:
            break
    except socket.timeout:
        pass
s.close()
text = buf.decode("utf-8", "replace")
idx = text.find(marker)
if idx >= 0:
    print(text[:idx].rstrip())
else:
    print(text)
