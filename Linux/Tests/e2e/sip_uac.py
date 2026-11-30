#!/usr/bin/env python3
"""A tiny SIP UAC for end-to-end tests: sends one INVITE in a chosen shape to a softphone that answers
automatically, ACKs the 200 OK (with an SDP answer when the INVITE had no offer), hangs up, and exits 0 only
if the call was answered with a usable SDP.

    sip_uac.py --target 127.0.0.1:15101 --sdp none --header 'Call-Info: <sip:pbx>;answer-after=0'
"""
import argparse, random, re, socket, sys, time

p = argparse.ArgumentParser()
p.add_argument("--target", required=True, help="host:port of the softphone")
p.add_argument("--user", default="1001")
p.add_argument("--port", type=int, default=0, help="local port (default: any)")
p.add_argument("--sdp", default="offer", choices=["offer", "none", "ulaw-ptime", "video", "many"])
p.add_argument("--header", action="append", default=[])
p.add_argument("--early-update", action="store_true", help="send an UPDATE without SDP after 180, as Asterisk does for connected line")
p.add_argument("--timeout", type=float, default=15)
a = p.parse_args()

host, port = a.target.rsplit(":", 1); port = int(port)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); sock.bind(("127.0.0.1", a.port)); sock.settimeout(0.3)
me, my_port = sock.getsockname()
call_id = "%x@e2e-uac" % random.getrandbits(64)
from_tag = "%x" % random.getrandbits(32)
ruri = f"sip:{a.user}@{host}:{port}"
cseq = 100

def sdp(kind):
    lines = ["v=0", f"o=- {random.getrandbits(31)} 1 IN IP4 {me}", "s=Asterisk", f"c=IN IP4 {me}", "t=0 0"]
    if kind == "ulaw-ptime":
        lines += ["m=audio 40000 RTP/AVP 0 101", "a=rtpmap:0 PCMU/8000", "a=rtpmap:101 telephone-event/8000",
                  "a=fmtp:101 0-16", "a=ptime:20", "a=maxptime:150", "a=sendrecv"]
    elif kind == "many":
        lines += ["m=audio 40000 RTP/AVP 107 9 0 8 3 18 110 101", "a=rtpmap:107 opus/48000/2", "a=fmtp:107 useinbandfec=1",
                  "a=rtpmap:9 G722/8000", "a=rtpmap:0 PCMU/8000", "a=rtpmap:8 PCMA/8000", "a=rtpmap:3 GSM/8000",
                  "a=rtpmap:18 G729/8000", "a=rtpmap:110 speex/8000", "a=rtpmap:101 telephone-event/8000",
                  "a=fmtp:101 0-16", "a=ptime:20", "a=maxptime:150", "a=sendrecv"]
    else:
        lines += ["m=audio 40000 RTP/AVP 0 8 101", "a=rtpmap:0 PCMU/8000", "a=rtpmap:8 PCMA/8000",
                  "a=rtpmap:101 telephone-event/8000", "a=fmtp:101 0-16", "a=sendrecv"]
        if kind == "video":
            lines += ["m=video 40002 RTP/AVP 99", "a=rtpmap:99 H264/90000", "a=sendrecv"]
    return "\r\n".join(lines) + "\r\n"

def request(method, uri, number, body="", extra=(), to_tag="", branch=None):
    branch = branch or f"z9hG4bK{random.getrandbits(48):x}"
    headers = [f"{method} {uri} SIP/2.0",
               f"Via: SIP/2.0/UDP {me}:{my_port};rport;branch={branch}",
               "Max-Forwards: 70",
               f'From: "Zendesk" <sip:5551234@{me}:{my_port}>;tag={from_tag}',
               f"To: <sip:{a.user}@{host}:{port}>{';tag=' + to_tag if to_tag else ''}",
               f"Call-ID: {call_id}", f"CSeq: {number} {method}",
               f"Contact: <sip:5551234@{me}:{my_port}>",
               "Allow: OPTIONS, INVITE, ACK, BYE, CANCEL, UPDATE, PRACK, INFO",
               "Supported: replaces, timer", "User-Agent: e2e-uac"] + list(extra)
    if body:
        headers.append("Content-Type: application/sdp")
    headers.append(f"Content-Length: {len(body.encode())}")
    sock.sendto(("\r\n".join(headers) + "\r\n\r\n" + body).encode(), (host, port))

def header(text, name):
    m = re.search(rf"^{name}:(.*)$", text, re.I | re.M)
    return m.group(1).strip() if m else ""

def fail(reason):
    print("FAIL:", reason); sys.exit(1)

invite_body = "" if a.sdp == "none" else sdp(a.sdp)
invite_branch = f"z9hG4bK{random.getrandbits(48):x}"
request("INVITE", ruri, cseq, invite_body, a.header, branch=invite_branch)
print(f"INVITE sent: sdp={a.sdp} headers={a.header} early_update={a.early_update}")

deadline = time.time() + a.timeout
to_tag = target = None
updated = answered = False
while time.time() < deadline:
    try:
        data, _ = sock.recvfrom(65535)
    except socket.timeout:
        continue
    text = data.decode(errors="replace")
    first = text.split("\r\n", 1)[0]
    if not first.startswith("SIP/2.0"):
        print("  <-", first)
        if first.startswith("BYE"):
            fail("the phone hung up")
        continue
    code = int(first.split()[1]); method = header(text, "CSeq").split()[-1]
    print("  <-", first, f"({method})")
    if method != "INVITE":
        continue
    if 100 < code < 200 and a.early_update and not updated and "tag=" in header(text, "To"):
        updated = True
        to_tag = re.search(r"tag=([^;>\s]+)", header(text, "To")).group(1)
        target = re.search(r"<([^>]+)>", header(text, "Contact")).group(1)
        request("UPDATE", target, cseq + 1, "", ['P-Asserted-Identity: "Customer" <sip:+15559876543@127.0.0.1>'], to_tag)
        print("  -> UPDATE (no SDP)")
    elif 200 <= code < 300:
        to_tag = re.search(r"tag=([^;>\s]+)", header(text, "To")).group(1)
        target = re.search(r"<([^>]+)>", header(text, "Contact")).group(1)
        body = text.split("\r\n\r\n", 1)[1]
        if "m=audio" not in body or not re.search(r"^m=audio [1-9]", body, re.M):
            fail("200 OK without a usable audio stream:\n" + body)
        # Late offer: the 200 OK carries the phone's offer and the ACK our answer.
        request("ACK", target, cseq, sdp("offer") if a.sdp == "none" else "", (), to_tag)
        print("  -> ACK", "(with SDP answer)" if a.sdp == "none" else "")
        print("  audio:", re.search(r"^m=audio.*$", body, re.M).group(0))
        answered = True
        break
    elif code >= 300:
        request("ACK", ruri, cseq, "", (), re.search(r"tag=([^;>\s]+)", header(text, "To")).group(1))
        fail(f"rejected: {first}")

if not answered:
    # Give up like a PBX does: CANCEL the INVITE and ACK the 487.
    request("CANCEL", ruri, cseq, branch=invite_branch)
    end = time.time() + 5
    while time.time() < end:
        try:
            data, _ = sock.recvfrom(65535)
        except socket.timeout:
            continue
        text = data.decode(errors="replace")
        if text.startswith("SIP/2.0 487"):
            request("ACK", ruri, cseq, "", (), re.search(r"tag=([^;>\s]+)", header(text, "To")).group(1), branch=invite_branch)
            print("  -> CANCEL, <- 487, -> ACK")
            break
    fail("no 200 OK within %ss" % a.timeout)
time.sleep(1)
request("BYE", target, cseq + 2, "", (), to_tag)
end = time.time() + 5
while time.time() < end:
    try:
        data, _ = sock.recvfrom(65535)
    except socket.timeout:
        continue
    text = data.decode(errors="replace")
    if text.startswith("SIP/2.0") and header(text, "CSeq").endswith("BYE"):
        print("  <-", text.split("\r\n", 1)[0], "(BYE)")
        break
print("PASS")
