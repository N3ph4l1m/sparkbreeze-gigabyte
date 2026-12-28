#!/usr/bin/env bash
# One-shot: deploy ESRT-GUID-adapted SparkBreeze loaders to this host and restart fan services.
# Safe to re-run (idempotent). Refuses to run if the repo files lack the Gigabyte GUIDs.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB=/usr/local/lib/spark-fan

echo "== Sanity: repo files carry the Gigabyte ESRT GUIDs"
grep -q "0cd286ff-a1c6-4b6f-8441-b05d35ff47d2" "$REPO/daemon/load_driver.py"
grep -q "4d1026a8-1c63-42be-8616-69725d4dfc2c" "$REPO/daemon/load_driver.py"
grep -q "0cd286ff-a1c6-4b6f-8441-b05d35ff47d2" "$REPO/daemon/spark_fan_daemon.py"
grep -q "4d1026a8-1c63-42be-8616-69725d4dfc2c" "$REPO/daemon/spark_fan_daemon.py"
echo "   OK"

echo "== Deploy to $LIB (sudo)"
sudo install -m 0755 "$REPO/daemon/load_driver.py" "$REPO/daemon/spark_fan_daemon.py" "$LIB/"

echo "== Restart spark-fan-module.service, then start spark-fan.service explicitly"
sudo systemctl restart spark-fan-module.service
sudo systemctl start spark-fan.service
sleep 2

echo
echo "== Service status"
systemctl --no-pager -l --full status spark-fan-module.service spark-fan.service || true
echo
echo "== Daemon status file"
cat /run/spark-fan/status.json 2>/dev/null || echo "(no /run/spark-fan/status.json yet)"
echo
echo "== Fan RPMs"
for h in /sys/class/hwmon/hwmon*; do
  for f in "$h"/fan*_input; do
    [ -e "$f" ] && echo "$(basename "$h")/$(basename "$f"): $(cat "$f")"
  done
done
