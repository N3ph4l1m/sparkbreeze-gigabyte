#!/usr/bin/env python3
"""Live SparkBreeze monitor - one line every 2s. Ctrl-C to stop."""
import glob, json, time
from pathlib import Path

def rd(p):
    try:
        return Path(p).read_text().strip()
    except Exception:
        return None

while True:
    parts = [time.strftime("%H:%M:%S")]
    d = None
    try:
        d = json.loads(Path("/run/spark-fan/status.json").read_text())
    except Exception:
        parts.append("daemon: NO status.json")
    fans = [rd(f) for f in sorted(glob.glob("/sys/class/hwmon/hwmon*/fan*_input"))]
    zones = []
    for f in glob.glob("/sys/class/thermal/thermal_zone*/temp"):
        v = rd(f)
        if v:
            try:
                zones.append(float(v) / 1000)
            except ValueError:
                pass
    parts.append("hwmon_fans=" + ",".join(x or "?" for x in fans))
    parts.append(f"zmax={max(zones):.1f}C" if zones else "zmax=?")
    if d:
        errs = {k: v for k, v in d.items() if k.endswith("_error") and v}
        parts.append(f"lvl={d.get('level')} feed={d.get('feed_deci_c')} hottest={d.get('hottest_c')} gpu={d.get('gpu_c')}")
        c = d.get("components_c") or {}
        parts.append(f"nvme={c.get('nvme')} mlx5={c.get('mlx5')}")
        parts.append(f"duty={d.get('duty_percent')} ec_rpm={d.get('rpm')} lease_ms={d.get('lease_ms')}")
        parts.append("ERRORS=" + str(errs) if errs else "errors=0")
    m = rd("/sys/devices/faux/dgx_spark_fan/status")
    if m:
        kv = dict(tok.split("=", 1) for tok in m.split() if "=" in tok)
        parts.append(f"module: active={kv.get('active')} policy={kv.get('policy_deci_c')} sent={kv.get('sent')}")
    print(" | ".join(parts), flush=True)
    time.sleep(2)
