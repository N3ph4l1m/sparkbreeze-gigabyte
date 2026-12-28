#!/usr/bin/env bash
# apply-fan-curve.sh - deploy the reshaped Gigabyte fan curve (daemon only) and restart spark-fan.service.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sudo -v
sudo install -m 0755 "$REPO/daemon/spark_fan_daemon.py" /usr/local/lib/spark-fan/spark_fan_daemon.py
sudo systemctl restart spark-fan.service
sleep 3
systemctl --no-pager -l status spark-fan.service | head -10
echo
cat /run/spark-fan/status.json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print("daemon:", {k:d[k] for k in ("level","feed_deci_c","hottest_c","duty_percent","rpm")})' 2>/dev/null || true
