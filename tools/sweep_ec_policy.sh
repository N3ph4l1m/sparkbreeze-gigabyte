#!/usr/bin/env bash
# sweep_ec_policy.sh - measure this EC's policy_deci_c -> duty/RPM curve.
# Pauses the fan daemon, samples the EC at each policy value, restores policy 0,
# and restarts the daemon. Run as your user; sudo prompts once.
set -euo pipefail

STATUS=/sys/devices/faux/dgx_spark_fan/status
POLICY=/sys/devices/faux/dgx_spark_fan/policy_deci_c

if [[ ! -e "$POLICY" ]]; then
  echo "ERROR: $POLICY missing - is spark-fan-module.service loaded?" >&2
  exit 1
fi
if [[ ! -r "$POLICY" ]]; then
  echo "Checking sudo credentials (will prompt if needed)..."
  sudo -v
fi

echo "Stopping fan daemon (module stays loaded)..."
sudo systemctl stop spark-fan.service
sleep 1

printf '%-28s %-10s %-22s %s\n' "time" "policy" "duty/module_rpm" "hwmon"
for p in 500 550 600 650 700 750 800 830 870 910 940 970 1010; do
  echo "$p" | sudo tee "$POLICY" >/dev/null
  sleep 7
  st=$(cat "$STATUS")
  duty=$(printf '%s' "$st" | grep -oE 'duty_percent=[0-9]+,[0-9]+' || true)
  rpm=$(printf '%s' "$st" | grep -oE ' rpm=[0-9]+,[0-9]+' || true)
  hw=$(cat /sys/class/hwmon/hwmon*/fan*_input 2>/dev/null | paste -sd, -)
  printf '%-28s %-10s %-22s %s\n' "$(date +%H:%M:%S)" "$p" "$duty $rpm" "hwmon=$hw"
done

echo "Restoring policy 0 and restarting daemon..."
echo 0 | sudo tee "$POLICY" >/dev/null
sleep 1
sudo systemctl start spark-fan.service
sleep 3
echo "spark-fan.service: $(systemctl is-active spark-fan.service)"
cat /run/spark-fan/status.json 2>/dev/null | head -c 200; echo
