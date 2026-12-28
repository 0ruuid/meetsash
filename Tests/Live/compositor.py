"""Run with CHECKS=Tests/Live/compositor.py scripts/live-test.sh."""
import json
import os
from pathlib import Path
import socket
import subprocess
import time


def ctl(*args):
    with socket.socket(socket.AF_UNIX) as client:
        client.connect(str(Path(os.environ["SASH_STATE_DIR"]) / "control.sock"))
        client.sendall((" ".join(map(str, args)) + "\n").encode())
        return b"".join(iter(lambda: client.recv(65536), b"")).decode().strip()


def state():
    return json.loads(ctl("list"))


def windows():
    return [w for s in state()["strips"] if s["visible"] for c in s["columns"] for w in c["windows"]]


def motion():
    return state()["motion"]


def until(condition, description):
    deadline = time.monotonic() + 3.5
    while time.monotonic() < deadline:
        if condition():
            return
        time.sleep(.025)
    raise AssertionError((description, motion(), [(w["id"], w["focused"], w["frame"]) for w in windows()]))


def send(app, action):
    subprocess.run([os.environ["PROBE"], "send", app, action], check=True)


def mouse(window):
    f = window["frame"]
    commands = [os.environ["PROBE"], "click", str(max(0, f["x"]) + 78), str(f["y"] + 196)]
    return subprocess.Popen(commands)


until(lambda: len(windows()) == 3, "fixtures started")
send("A", "close A2")
until(lambda: len(windows()) == 2, "two independent windows")
time.sleep(.4)
ctl("focus", "first")
time.sleep(.45)
ctl("width", ".54")
time.sleep(.5)
ctl("width", "match")
time.sleep(.65)
for _ in range(3):
    ctl("focus", "last")
    time.sleep(.72)
    ctl("test", "compositor-warm")
    time.sleep(.32)
    ctl("focus", "first")
    time.sleep(.72)
    ctl("test", "compositor-warm")
    time.sleep(.32)
    if motion()["status"] == "ready":
        break
until(lambda: motion()["status"] == "ready", "capture frames")
first, second = windows()
order = [first["id"], second["id"]]

def handoff(operation, target, label):
    before = motion()
    operation()
    until(lambda: motion()["active"] and motion()["starts"] == before["starts"] + 1, label + " begins")
    until(lambda: not motion()["active"], label + " lands")
    after = motion()
    assert after["completed"] == before["completed"] + 1 and after["lastLanded"] == target, (label, before, after)
    assert after["timeouts"] == before["timeouts"], (label, before, after)


before = motion()
click = mouse(second)
until(lambda: motion()["active"], "native click starts the compositor")
click.wait(timeout=2)
first_surface = ctl("test", "compositor-surface")
assert int(first_surface) > 0
for target in [first, second] * 3:
    assert ctl("test", "compositor-click", target["id"]) == "clicked"
    assert ctl("test", "compositor-surface") == first_surface
    time.sleep(.05)
until(lambda: not motion()["active"], "wait for handoff")
after = motion()
assert after["completed"] == before["completed"] + 1 and after["reversals"] == before["reversals"] + 6, after
assert after["timeouts"] == before["timeouts"], after
assert [w["id"] for w in windows()] == order and windows()[1]["focused"]
print("ok   real click, six reversals on one surface, one verified handoff", flush=True)

def probe(*args):
    subprocess.run([os.environ["PROBE"], *map(str, args)], check=True)

handoff(lambda: ctl("focus", "west"), first["id"], "left focus command")
print("ok   left focus command uses the compositor", flush=True)
handoff(lambda: ctl("jump", 2), second["id"], "numbered jump")
print("ok   numbered jump uses the compositor", flush=True)

current = windows()[1]["frame"]
probe("move", max(0, current["x"]) + 120, current["y"] + 200)
until(lambda: motion()["status"] == "ready", "cache for Option-wheel")
handoff(lambda: probe("wheel", 1), first["id"], "Option-wheel")
print("ok   Option-wheel uses the compositor", flush=True)
handoff(lambda: ctl("test", "scroll", 36, -42, "option"), second["id"], "trackpad release")
print("ok   trackpad release uses the compositor", flush=True)

handoff(lambda: ctl("layout", "2"), second["id"], "grid")
assert any(s["visible"] and s["layout"] == "2" for s in state()["strips"])
time.sleep(.72)
ctl("test", "compositor-warm")
until(lambda: motion()["status"] == "ready", "cache for grid")
handoff(lambda: ctl("layout", "strip"), second["id"], "return to strip")
assert [w["id"] for w in windows()] == order
print("ok   grid and strip transitions land on the requested layout", flush=True)

time.sleep(.72)
ctl("test", "compositor-warm")
until(lambda: motion()["status"] == "ready", "cache for width change")
before_width = windows()[1]["frame"]["width"]
handoff(lambda: ctl("width", ".48"), second["id"], "width change")
assert windows()[1]["frame"]["width"] != before_width
print("ok   width change uses the compositor", flush=True)

time.sleep(.72)
ctl("test", "compositor-warm")
until(lambda: motion()["status"] == "ready", "cache for swap")
handoff(lambda: ctl("move", "west"), second["id"], "swap columns")
assert [w["id"] for w in windows()] == order[::-1]
print("ok   swapping columns animates and changes their order", flush=True)

# The window snapshots expire while the pointer is still. A new burst must
# use the last requested destination even when the first request has to wait.
until(lambda: motion()["status"] == "preparing", "snapshots expire while idle")
before = motion()
for direction in ("east", "west", "east", "west", "east"):
    ctl("focus", direction)
until(lambda: not (motion()["active"] or motion()["queued"]) and windows()[1]["focused"],
      "cold shortcut burst lands on the last request")
after = motion()
assert after["timeouts"] == before["timeouts"], (before, after)
assert [w["id"] for w in windows()] == order[::-1]
print("ok   cold snapshot burst uses the last requested column without changing order", flush=True)
