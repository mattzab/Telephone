#!/usr/bin/env python3
"""Click-to-call check over the Asterisk Manager Interface: originates a call to the agent's phone (the way
dialers such as a Zendesk app do), and passes once the agent leg was answered and Asterisk went on to ring
the customer and the customer's channel is up.

    ami_originate.py --channel PJSIP/1001 --exten 1002 --customer PJSIP/1002
"""
import argparse, socket, sys, time

p = argparse.ArgumentParser()
p.add_argument("--host", default="127.0.0.1")
p.add_argument("--port", type=int, default=5038)
p.add_argument("--user", default="e2e")
p.add_argument("--secret", default="e2e-secret")
p.add_argument("--channel", required=True, help="agent channel to originate, e.g. PJSIP/1001 or Local/agent@agents")
p.add_argument("--context", default="from-internal")
p.add_argument("--exten", required=True, help="customer extension dialled once the agent answers")
p.add_argument("--customer", required=True, help="customer channel prefix that must come up, e.g. PJSIP/1002")
p.add_argument("--timeout", type=float, default=30)
a = p.parse_args()

sock = socket.create_connection((a.host, a.port), timeout=5)
buffer = b""

def send(fields):
    sock.sendall(("".join(f"{k}: {v}\r\n" for k, v in fields) + "\r\n").encode())

def messages(deadline):
    global buffer
    while time.time() < deadline:
        while b"\r\n\r\n" in buffer:
            block, buffer = buffer.split(b"\r\n\r\n", 1)
            fields = {}
            for line in block.decode(errors="replace").split("\r\n"):
                if line.startswith("Output: "):
                    fields["Output"] = fields.get("Output", "") + line[8:] + "\n"
                elif ": " in line:
                    k, v = line.split(": ", 1)
                    fields.setdefault(k, v)
            yield fields
        sock.settimeout(max(0.1, deadline - time.time()))
        try:
            data = sock.recv(65536)
        except socket.timeout:
            return
        if not data:
            return
        buffer += data

def command(cmd, deadline):
    action_id = "cmd%f" % time.time()
    send([("Action", "Command"), ("Command", cmd), ("ActionID", action_id)])
    for m in messages(deadline):
        if m.get("ActionID") == action_id:
            return m.get("Output", "")
    return ""

send([("Action", "Login"), ("Username", a.user), ("Secret", a.secret)])
for m in messages(time.time() + 5):
    if m.get("Response") in ("Success", "Error"):
        if m["Response"] != "Success":
            sys.exit("FAIL: AMI login: %s" % m.get("Message"))
        break

send([("Action", "Originate"), ("ActionID", "click-to-call"), ("Channel", a.channel), ("Context", a.context),
      ("Exten", a.exten), ("Priority", "1"), ("CallerID", '"Zendesk" <5551234>'), ("Async", "true"),
      ("Timeout", str(int(a.timeout * 1000)))])
print(f"Originate {a.channel} -> {a.exten}@{a.context}")
deadline = time.time() + a.timeout + 5
result = None
for m in messages(deadline):
    if m.get("Event") == "OriginateResponse" and m.get("ActionID") == "click-to-call":
        result = m
        break
if not result:
    sys.exit("FAIL: no OriginateResponse: the agent phone never answered")
print(f"  OriginateResponse: {result.get('Response')} (reason {result.get('Reason')})")
if result.get("Response") != "Success":
    sys.exit("FAIL: Asterisk could not reach the agent phone")

up = False
end = time.time() + 15
while time.time() < end and not up:
    out = command("core show channels concise", time.time() + 3)
    for line in out.splitlines():
        fields = line.split("!")
        if fields[0].startswith(a.customer) and len(fields) > 4 and fields[4] == "Up":
            up = True
    if not up:
        time.sleep(0.5)
print("  channels:\n    " + "\n    ".join(l for l in out.splitlines() if "!" in l))
command("channel request hangup all", time.time() + 3)
if not up:
    sys.exit("FAIL: the customer leg never came up after the agent answered")
print("PASS")
