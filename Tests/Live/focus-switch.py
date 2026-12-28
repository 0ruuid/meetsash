"""Run with CHECKS=Tests/Live/focus-switch.py scripts/live-test.sh."""
import json
import os
import socket
import subprocess
import time
from pathlib import Path


def ctl(*args):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(str(Path(os.environ["SASH_STATE_DIR"]) / "control.sock"))
        s.sendall((" ".join(map(str, args)) + "\n").encode())
        return b"".join(iter(lambda: s.recv(65536), b"")).decode().strip()


def send(app, text):
    subprocess.run([os.environ["PROBE"], "send", app, text], check=True)


def strip():
    state = json.loads(ctl("list"))
    return next(s for s in state["strips"] if s["visible"] and s["columns"])


def windows():
    return [c["windows"][0] for c in strip()["columns"]]


def active():
    return next((w["title"] for w in windows() if w["focused"]), None)


def read_motion():
    return json.loads(ctl("list"))["motion"]


def server_frames():
    frames = {}
    for line in subprocess.check_output([os.environ["PROBE"], "frames"], text=True).splitlines():
        id, x, y, w, h, _ = line.split()
        frames[int(id)] = tuple(map(float, (x, y, w, h)))
    return frames


def layouts_match():
    actual = server_frames()
    for window in windows():
        if not window["visible"]:
            continue
        f = window["frame"]
        expected = tuple(f[c] for c in ("x", "y", "width", "height"))
        if window["id"] not in actual:
            return False
        count = 4 if f["x"] >= 0 and f["x"] + f["width"] <= max_x else 2
        if any(abs(x-y) > 3 for x, y in zip(actual[window["id"]][:count], expected[:count])):
            return False
    return True


def until(predicate, info):
    for _ in range(120):
        if predicate():
            return
        time.sleep(.02)
    raise AssertionError((info, windows(), server_frames()))


config = Path(os.environ["SASH_CONFIG_DIR"]) / "sash.toml"
temporary = config.with_suffix(".tmp")
temporary.write_text("[look]\ncomposite_slides = false\n")
temporary.replace(config)
time.sleep(.15)

max_x = float(subprocess.check_output([os.environ["PROBE"], "display-width"], text=True))
until(lambda: len(windows()) == 3, "fixtures")
send("A", "close A2")
until(lambda: len(windows()) == 2, "two windows")
time.sleep(.3)

ctl("focus", "first")
time.sleep(.5)
ctl("width", ".63")
time.sleep(.4)
ctl("width", "match")
time.sleep(.7)
until(layouts_match, "initial real and planned bounds match")
first, other = windows()
assert all(w["visible"] for w in windows()), windows()
assert active() == first["title"], windows()
initial = {w["id"]: w["frame"] for w in windows()}
ids = [w["id"] for w in windows()]

def click(window):
    x, y, width, _ = server_frames()[window["id"]]
    left, right = max(0, x), min(max_x, x + width)
    assert right - left > 20, (window, left, right)
    # Aim toward the edge where the column is visible, away from the other fixture.
    screen_x = right - 78 if x + width >= max_x - 1 else left + 78
    if right - left < 160:
        screen_x = (left + right) / 2
    subprocess.run([os.environ["PROBE"], "click", str(screen_x), str(y + 196)], check=True)


def direct_click(target):
    # Watch server geometry throughout a real click, to count intermediate positions.
    probe = subprocess.Popen([os.environ["PROBE"], "serve"], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, text=True)
    try:
        probe.stdin.write("watch 0.9\n")
        probe.stdin.flush()
        time.sleep(.08)
        click(target)
        until(lambda: active() == target["title"], "partial window focused")
        rows = iter(probe.stdout.readline, ".\n")
        positions = {id: set() for id in ids}
        latest = {}
        extra_gap = []
        samples = []
        for row in rows:
            if not row:
                break
            _, id, x, width = row.split()
            id = int(id)
            if id in positions:
                x, width = float(x), float(width)
                positions[id].add(x)
                latest[id] = (x, width)
                if all(i in latest for i in ids):
                    left, right = (latest[i] for i in ids)
                    extra_gap.append(max(0, right[0] - left[0] - left[1] - 8))
                    samples.append((extra_gap[-1], left, right))
        until(layouts_match, "real windows reach the focus destination")
        assert all(len(values) >= 2 for values in positions.values()), (
            "the direct focus command must reach the destination", positions)
        assert read_motion()["starts"] == 0, "direct fallback must not present a compositor"
        print("  distinct window positions:", [len(positions[i]) for i in ids],
              "max extra space:", round(max(extra_gap, default=0)), "pt", flush=True)
        if extra_gap and max(extra_gap) > 100:
            print("  gap sample:", max(samples), "initial:", target["frame"], flush=True)
    finally:
        probe.terminate()
        probe.wait()


direct_click(other)
row = windows()
assert row[-1]["frame"]["x"] < initial[other["id"]]["x"], row
direct_click(row[0])
assert [w["id"] for w in windows()] == ids
print("ok   clicking partly visible windows reaches both destinations with compositing disabled", flush=True)

# The default trackpad gesture accumulates travel, then applies one destination.
before = strip()["scroll"]
real_before = server_frames()
assert ctl("test", "scroll", 44, -34, "option") == "tap on"
time.sleep(.12)
assert strip()["scroll"] == before and server_frames() == real_before, "windows must hold during the gesture"
until(lambda: strip()["scroll"] != before and layouts_match(), "gesture lands after release")
assert [w["id"] for w in windows()] == ids
print("ok   gesture holds positions until release, then lands once", flush=True)

ctl("focus", "first")
until(lambda: active() == windows()[0]["title"] and layouts_match(), "first column for width setup")
time.sleep(.3)
ctl("width", ".42")
time.sleep(.65)
until(lambda: windows()[0]["frame"]["width"] < max_x * .49 and layouts_match(), "first new width")
ctl("width", "match")
time.sleep(.75)
until(lambda: layouts_match() and all(
    w["frame"]["x"] >= 0 and w["frame"]["x"] + w["frame"]["width"] <= max_x for w in windows()
), "fully visible real windows")
first, other = windows()
initial = {w["id"]: w["frame"] for w in windows()}
assert all(f["x"] >= 0 and f["x"] + f["width"] <= max_x for f in initial.values()), initial

# Use real activation notifications from each fixture, just by clicking their visible content.
for target in (other, first) * 6:
    click(target)
    until(lambda: active() == target["title"], "click focus on " + target["title"])
    time.sleep(.052)
    row = windows()
    assert [w["id"] for w in row] == ids, row
    assert {w["id"]: w["frame"] for w in row} == initial, (initial, row)
print("ok   twelve real focus changes keep visible windows in place", flush=True)

# Simulate a late frame change immediately after a plain click. The pointer has
# crossed no drag threshold, so Sash must heal the frame without reordering.
f = first["frame"]
x = int(other["frame"]["x"] + 300)
y = int(f["y"] + 200)
ctl("test", "mouse", "down", x, y)
ctl("test", "mouse", "up", x, y)
send(first["title"][0], "nudge " + first["title"])
time.sleep(.5)
assert [w["id"] for w in windows()] == ids
assert {w["id"]: w["frame"] for w in windows()} == initial, windows()
print("ok   late position notifications after a click do not trigger a reorder", flush=True)

# A deliberately selected off-screen column must still be brought into view.
ctl("width", "1")
time.sleep(.4)
ctl("width", "match")
time.sleep(.5)
first, other = windows()
assert not other["visible"], (first, other)
before = strip()["scroll"]
ctl("focus", "last")
until(lambda: active() == other["title"] and windows()[-1]["visible"], "reveal next column")
time.sleep(.4)
assert strip()["scroll"] != before
assert [w["id"] for w in windows()] == ids
print("ok   selecting an off-screen column reveals it without changing order", flush=True)
