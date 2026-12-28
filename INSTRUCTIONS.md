# SparkBreeze on GIGABYTE AI TOP ATOM — Console Instructions

**Platform:** GIGABYTE AI TOP ATOM (GB10), board `P4242`, EC firmware `3.13.7`
**What this does:** installs SparkBreeze, a fan controller, signed with a new local key (MOK).
**Warning:** the reboot in Step 3 takes the machine down — anything it runs (inference endpoints, containers) will be unavailable until it is back. Do it at a convenient time.

> The MOK password you pick in Step 1 is needed again at the blue screen in Step 3.
> Pick something you will not forget for the next 10 minutes. It is only used once.

---

## Step 1 — Stage the install (from SSH, or a terminal on the Spark)

From the repository root:

```bash
sudo bash scripts/bootstrap-node.sh --no-reboot
```

- It will ask for your **sudo password** first.
- Then it will ask: **"Set a one-time MOK password (8 to 16 characters, entered twice)"** — type your chosen password, twice. Nothing shows on screen as you type; that's normal.
- The script builds the kernel module, signs it, installs the services, and queues the key for enrollment.
- It ends with `BOOTSTRAP_MOK_STAGED` and "Skipping reboot (--no-reboot)".

If it ends with an ERROR instead, stop and check `/var/log/sparkbreeze-bootstrap.log`.

**Do not reboot yet.** Finish reading first.

---

## Step 2 — Get to the console

Plug a monitor into the Spark's HDMI port and a USB keyboard in.
(Are you already at the console? Fine — just make sure Step 1 finished.)

---

## Step 3 — Reboot into the blue enrollment screen

```bash
sudo reboot
```

Wait. Within a minute you should see a **blue screen: "Perform MOK management"** (Shim MokManager).
It has a 60-second countdown. If it times out, no harm — see "If you missed the blue screen" below.

### On the blue screen, do exactly this:

1. Select **"Enroll MOK"** → press Enter
2. Select **"Continue"** → press Enter
3. Select **"Yes"** → press Enter
4. Type the **one-time MOK password** from Step 1 → press Enter
5. It should say enrollment succeeded → select **"Reboot"** → press Enter

The machine reboots into normal Ubuntu.

### If you missed the blue screen (timeout / wrong key / powered off)

Nothing is broken. From SSH or a terminal, in the repository root:

```bash
sudo bash scripts/bootstrap-node.sh --no-reboot
sudo reboot
```

(The key is already queued, so it won't ask for a password again — it just re-stages and reboots. The blue screen will appear again.)

---

## Step 4 — The power-cycle step (do NOT skip)

After the enrollment reboot, the EC firmware can latch on warm reboots (known bug on Founders Edition Sparks; treating the Gigabyte the same way to be safe).

**The safe procedure — do this even if the machine looks fine:**

1. From the console or SSH: `sudo poweroff`
2. **Unplug the power cable from the Spark for 60 seconds.** (Count it. Time actually passes.)
3. Plug it back in and power it on normally.

If you instead see symptoms like the fans reading 0 RPM or an RTC input/output error, this power-cycle is also the fix.

---

## Step 5 — Confirm it's running

On the Spark (terminal) or from SSH:

```bash
systemctl status spark-fan-module.service spark-fan.service --no-pager
cat /run/spark-fan/status.json
cat /sys/devices/faux/dgx_spark_fan/status
```

Both services should be **active (running)**, and `status.json` should show the daemon level, hottest temperature, duty and fan RPM. The fans should audibly speed up under load and slow down when idle — that's the controller working.

---

## Helper scripts (this fork)

These tools live in `scripts/` and `tools/` and were used to adapt and verify this fork on the Gigabyte AI TOP ATOM. Run them from the repository root as your normal user; they prompt for `sudo` where needed.

- `scripts/deploy-loaders.sh` — install `load_driver.py` + `spark_fan_daemon.py` into `/usr/local/lib/spark-fan/` and restart both units. Idempotent; refuses to run if the repo lacks the Gigabyte ESRT class GUID pins.
- `scripts/apply-fan-curve.sh` — install only the daemon and restart `spark-fan.service` (fast iteration on `STEPS` / hysteresis in `daemon/spark_fan_daemon.py`).
- `scripts/prove-sparkbreeze.sh` — staged verification: read-only coexistence (`stage1-readonly.sh`), live EC steps and lease expiry (`stage2-live-test.sh`), then a bounded stock-vs-SparkBreeze A/B. Writes `~/sparkbreeze-proof-<timestamp>/`.
- `tools/watch_fan.py` — live 2 s monitor: daemon status, hwmon tachs, thermal zones and module error counters. `python3 tools/watch_fan.py`, Ctrl-C to stop.
- `tools/sweep_ec_policy.sh` — pause the fan daemon, sweep `policy_deci_c` from 500 to 1010, restore `0` and restart the daemon. Prints this EC's duty/RPM table; run at idle.

---

## Rollback (if you ever want it off)

```bash
sudo systemctl disable --now spark-fan.service spark-fan-module.service
sudo rmmod dgx_spark_fan
```

The machine returns to NVIDIA's stock fan curve immediately. The enrolled MOK key only trusts this one fan-control module; it cannot be removed with mokutil, but it is inert without the module installed.

---

## Quick reference

| Thing | Value |
|---|---|
| Platform | GIGABYTE AI TOP ATOM (GB10), board `P4242`, EC `3.13.7` |
| Install | repository root (`scripts/`, `tools/`) |
| Bootstrap log | `/var/log/sparkbreeze-bootstrap.log` |
| MOK keypair | `/var/lib/sparkbreeze/mok/` |
| Live status | `/run/spark-fan/status.json` |
| One-time MOK password | set in Step 1, used once in Step 3 |
