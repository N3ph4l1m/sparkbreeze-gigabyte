#!/usr/bin/env bash
# prove-sparkbreeze.sh - full as-intended proof for a Gigabyte AI TOP ATOM
#
# Phase 1: builder staged verification
#   stage1-readonly.sh  : read_only=1 coexistence, -EROFS write rejection, owner unchanged
#   stage2-live-test.sh : live 910/970 EC steps (~3500/4335 RPM), 10s lease auto-release,
#                         35s host-silence hardware revert (auto_renew=0)
# Phase 2: A/B benefit proof - identical bounded CPU load (16 cores x 8 min)
#   Arm S: factory EC control (both services stopped, module removed)
#   Arm B: SparkBreeze active (production services)
#   Same cooldown gate and sampler for both; abort at >=80C or zero RPM.
#
# Output: ~/sparkbreeze-proof-<ts>/{proof.log,samples-*.tsv,window-*,summary.txt}
# Run as your normal user from a terminal that stays open (sudo asked where needed).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUTDIR="$HOME/sparkbreeze-proof-$TS"
mkdir -p "$OUTDIR"
LOG="$OUTDIR/proof.log"
exec > >(tee "$LOG") 2>&1

echo "Prompting for the sudo password once up front (cached for the run)..."
sudo -v

LOAD_CORES=16
LOAD_SECS=480
SAMPLE_EVERY=5
ABORT_C=80.0

zmax_c()   { awk '{if($1>m)m=$1}END{printf "%.1f", m/1000}' /sys/class/thermal/thermal_zone*/temp; }
gpu_c()    { nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | tr -d ' ' || echo na; }
acpi_rpms(){ cat /sys/class/hwmon/hwmon*/fan*_input 2>/dev/null | paste -sd, - || echo "0,0"; }

stop_load() {
  pkill -TERM -f "while :; do :; done" 2>/dev/null || true
  sleep 1
  pkill -KILL -f "while :; do :; done" 2>/dev/null || true
  wait 2>/dev/null || true
}
trap 'echo "interrupted - stopping load"; stop_load; exit 130' INT TERM

sample_line() {  # $1=tag -> one TSV line: ts tag zmax gpu fan1 fan2 level duty
  local tag="$1" z g rpms r1 r2 lvl="" duty=""
  z="$(zmax_c)"; g="$(gpu_c)"; rpms="$(acpi_rpms)"
  r1="${rpms%%,*}"; r2="${rpms##*,}"
  if [[ "$tag" == "sparkbreeze" && -r /run/spark-fan/status.json ]]; then
    read -r lvl duty < <(python3 -c 'import json;d=json.load(open("/run/spark-fan/status.json"));print(d.get("level",""),(d.get("duty_percent") or ["",""])[0])' 2>/dev/null) || true
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$tag" "$z" "$g" "$r1" "$r2" "$lvl" "$duty"
}

run_load_arm() {  # $1=tag
  local tag="$1" start end z rmin aborted=0
  start="$(date +%s)"; end=$((start + LOAD_SECS))
  echo "$start $end" > "$OUTDIR/window-$tag"
  echo "--- load arm '$tag': $LOAD_CORES cores x ${LOAD_SECS}s"
  for ((i=0; i<LOAD_CORES; i++)); do
    timeout "$LOAD_SECS" bash -c 'while :; do :; done' &
  done
  local deadline=$((end + 60))
  while (( $(date +%s) < deadline )); do
    local line; line="$(sample_line "$tag")"
    echo "$line" >> "$OUTDIR/samples-$tag.tsv"
    z="$(printf '%s' "$line" | cut -f3)"
    rmin="$(printf '%s' "$line" | cut -f5,6 | tr '\t' '\n' | sort -n | head -1)"
    if awk "BEGIN{exit !($z >= $ABORT_C)}"; then
      echo "ABORT: thermal ceiling ${z}C >= ${ABORT_C}C - killing load"; aborted=1; break
    fi
    if [[ "${rmin:-0}" -le 0 ]]; then
      echo "ABORT: zero RPM reading - killing load"; aborted=1; break
    fi
    sleep "$SAMPLE_EVERY"
  done
  stop_load
  if (( aborted )); then echo "Load aborted - see $LOG" >&2; exit 1; fi
  echo "--- load arm '$tag' complete"
}

cooldown_gate() {  # $1=reference C
  local ref="$1" z waited=0
  while true; do
    z="$(zmax_c)"
    if awk "BEGIN{exit !($z <= $ref + 2)}"; then echo "  cooled to ${z}C (target <= $(awk "BEGIN{print $ref+2}")C)"; return 0; fi
    sleep 15; waited=$((waited + 15))
    echo "  cooldown: ${z}C (waited ${waited}s)"
    if (( waited >= 720 )); then echo "  WARNING: cooldown timed out at ${z}C; proceeding"; return 0; fi
  done
}

echo "================ PHASE 1: builder staged verification ================"
echo "--- stopping production services (stage scripts own the module exclusively)"
sudo systemctl stop spark-fan.service spark-fan-module.service
echo "--- stage 1: zero-write read-only verification"
sudo bash "$REPO/scripts/stage1-readonly.sh"
echo "--- stage 2: live EC write + fail-safe verification"
sudo bash "$REPO/scripts/stage2-live-test.sh"
echo "--- restoring production services"
sudo systemctl start spark-fan-module.service
sudo systemctl start spark-fan.service
sleep 5
systemctl is-active spark-fan-module.service spark-fan.service

echo
echo "================ PHASE 2: A/B benefit proof ================"
REF="$(zmax_c)"
echo "reference zmax: ${REF}C (cooldown gates target <= REF+2C)"

echo "--- Arm S: factory EC control (services stopped, module removed)"
sudo -v
sudo systemctl stop spark-fan.service spark-fan-module.service
if [[ -d /sys/module/dgx_spark_fan ]]; then echo "ERROR: module still loaded"; exit 1; fi
echo "    module absent - stock EC fan control in effect"
cooldown_gate "$REF"
run_load_arm stock

echo "--- Arm B: SparkBreeze active"
sudo -v
sudo systemctl start spark-fan-module.service
sudo systemctl start spark-fan.service
sleep 5
systemctl is-active spark-fan-module.service spark-fan.service
cooldown_gate "$REF"
run_load_arm sparkbreeze

echo
echo "================ SUMMARY ================"
python3 - "$OUTDIR" "$LOAD_SECS" <<'PY' | tee "$OUTDIR/summary.txt"
import sys, os
outdir, load_secs = sys.argv[1], int(sys.argv[2])

def arm(tag):
    winf = os.path.join(outdir, f"window-{tag}")
    if not os.path.exists(winf):
        return None
    start, end = map(int, open(winf).read().split())
    rows = []
    sf = os.path.join(outdir, f"samples-{tag}.tsv")
    if os.path.exists(sf):
        for ln in open(sf):
            p = ln.rstrip("\n").split("\t")
            if len(p) >= 6 and start + 30 <= int(p[0]) <= end:
                rows.append(p)
    if not rows:
        return None
    z   = [float(r[2]) for r in rows]
    g   = [float(r[3]) for r in rows if r[3] not in ("", "na")]
    f1  = [int(r[4]) for r in rows]
    f2  = [int(r[5]) for r in rows]
    lv  = [int(r[6]) for r in rows if r[6] != ""]
    out = {
        "n": len(rows),
        "zmax_peak": max(z), "zmax_avg": sum(z)/len(z),
        "gpu_peak": max(g) if g else float("nan"), "gpu_avg": sum(g)/len(g) if g else float("nan"),
        "fan_min": min(min(f1), min(f2)), "fan_max": max(max(f1), max(f2)),
        "fan_avg": sum(f1+f2)/(len(f1)+len(f2)),
    }
    if lv:
        from collections import Counter
        c = Counter(lv)
        out["level_max"] = max(lv)
        out["level_dist"] = dict(sorted(c.items()))
    return out

s, b = arm("stock"), arm("sparkbreeze")
if not s or not b:
    print("MISSING DATA - inspect samples files in", outdir); sys.exit(1)

hdr = f"{'metric':<28}{'Stock (S)':>14}{'SparkBreeze (B)':>16}{'delta':>12}"
print(hdr); print("-" * len(hdr))
def row(name, vs, vb, fmt="{:.1f}", unit=""):
    d = vb - vs
    print(f"{name:<28}{fmt.format(vs)+unit:>14}{fmt.format(vb)+unit:>16}{('+' if d>=0 else '')+fmt.format(d):>12}")
row("peak SoC/zone temp C", s["zmax_peak"], b["zmax_peak"])
row("avg SoC/zone temp C", s["zmax_avg"], b["zmax_avg"])
row("peak GPU temp C", s["gpu_peak"], b["gpu_peak"], unit="")
row("avg GPU temp C", s["gpu_avg"], b["gpu_avg"])
row("fan RPM min", s["fan_min"], b["fan_min"], "{:.0f}")
row("fan RPM max", s["fan_max"], b["fan_max"], "{:.0f}")
row("fan RPM avg", s["fan_avg"], b["fan_avg"], "{:.0f}")
print(f"{'level distribution (B)':<28}{b.get('level_dist','-')}")
print(f"{'max level reached (B)':<28}{b.get('level_max','-')}")
print()
print("Verdict guidance: B escalates fans (level>=1, fan_max >> stock) with lower peak temps => working as intended.")
PY

echo
echo "Final state:"
systemctl is-active spark-fan-module.service spark-fan.service
cat /sys/devices/faux/dgx_spark_fan/status 2>/dev/null | tr ' ' '\n' | grep -E "^(active|policy_c|rpm|sent|.*error)=" || true
echo
echo "PROOF COMPLETE. Artifacts: $OUTDIR"
