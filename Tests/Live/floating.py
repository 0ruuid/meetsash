"""CHECKS=Tests/Live/floating.py scripts/live-test.sh"""
import json, os, subprocess, time
from pathlib import Path

def ctl(*args):
    return subprocess.check_output([os.environ["CTL"], *args], text=True)

def order():
    probe.stdin.write("order\n"); probe.stdin.flush()
    ids = []
    for line in probe.stdout:
        if line == ".\n": return ids
        ids.append(int(line))
    raise RuntimeError("probe stopped")

def select_float():
    subprocess.run([os.environ["PROBE"], "send", "B", "key B1"], check=True)
    time.sleep(0.35)
    row = order()
    assert row[0] == floating, ("selecting the floating window should put it in front", row, floating)

# Let B become active once. The fixture launches in the background.
initial = json.loads(ctl("list"))
columns = next(s["columns"] for s in initial["strips"] if s["visible"] and s["columns"])
ctl("jump", str(next(i for i, c in enumerate(columns, 1) if c["windows"][0]["title"] == "B1")))
time.sleep(0.5)

# Only the live test's private config, never the user's settings.
config = Path(os.environ["WORK"]) / "config" / "sash.toml"
temp = config.with_suffix('.tmp')
temp.write_text('[look]\nanimation_ms = 600\n[apps]\n"dev.sash.fixture.b" = "float"\n')
temp.replace(config)
time.sleep(1)
state = json.loads(ctl("list"))
floating = next(w["id"] for w in state["floating"] if w["title"] == "B1")
tiles = [w["id"] for s in state["strips"] for c in s["columns"] for w in c["windows"]]
assert len(tiles) == 2, tiles
probe = subprocess.Popen([os.environ["PROBE"], "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
ctl("focus", "first"); time.sleep(0.8)
ctl("width", "1"); ctl("width", "match"); time.sleep(0.8)

# The final order alone cannot catch a float flashing between the departing and incoming tiles.
for direction in ("last", "first"):
    select_float()
    ctl("focus", direction)
    time.sleep(0.15)
    for _ in range(4):
        row = order()
        assert all(row.index(i) < row.index(floating) for i in tiles), (direction, row, floating)
        time.sleep(0.05)
    time.sleep(0.5)
    print("ok   both tiles cover the float while sliding to", direction)

select_float()
ctl("test", "scroll", "25", "-40", "option")
time.sleep(0.17)
row = order()
assert all(row.index(i) < row.index(floating) for i in tiles), row
time.sleep(1)
select_float()
print("ok   swipe lowers the float and selecting it brings it back")
