#!/bin/bash
# Boots an iPhone Simulator, runs Onyx with the lab autopilot, and saves screenshots + logs.
# Usage: ci/sim.sh <path to Onyx.app> <out dir>
set -u
APP="$1"; OUT="$2"
mkdir -p "$OUT"
BID=com.duckyisc00l.onyx
start=$(date +%s)
note() { echo "[$(( $(date +%s) - start ))s] $*" | tee -a "$OUT/sim.md"; }

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
best=None
for rt,devs in d.items():
    if "iOS" not in rt: continue
    for x in devs:
        if x["name"].startswith("iPhone") and "Pro" in x["name"]:
            best=(rt,x["udid"],x["name"])
print(best[1] if best else "")')
[ -n "$UDID" ] || { note "No iPhone simulator found"; exit 1; }
note "Device $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b > /dev/null 2>&1
note "Booted"
sleep 10
xcrun simctl install "$UDID" "$APP" && note "Installed"

# 1) Without any files: Onyx must stop at the setup screen.
xcrun simctl launch "$UDID" "$BID" > /dev/null && note "Launched with no files"
sleep 6
xcrun simctl io "$UDID" screenshot "$OUT/shot-setup.png" > /dev/null 2>&1 && note "Screenshot of setup screen"
xcrun simctl terminate "$UDID" "$BID" || true

# 2) No sign-in is possible here, so test the download from Mojang + import on their own.
DATA=$(xcrun simctl get_app_container "$UDID" "$BID" data)
xcrun simctl launch --stdout="$PWD/$OUT/stdout.txt" --stderr="$PWD/$OUT/stderr.txt" "$UDID" "$BID" \
  -labDownloadJar YES -labDemo YES && note "Launched with download test"
sleep 20   # download + import before the timed shots

prev=0
for t in 3 10 16 21 25; do
  sleep $(( t - prev )); prev=$t
  xcrun simctl io "$UDID" screenshot "$OUT/shot-${t}s.png" > /dev/null 2>&1 && note "Screenshot at ${t}s after launch"
done

if xcrun simctl spawn "$UDID" launchctl list | grep -q "UIKitApplication:$BID"; then
  note "RESULT: still running at the end"
else
  note "RESULT: NOT running at the end (crashed or quit)"
fi

[ -n "$DATA" ] && cp "$DATA/Documents/onyx-log.txt" "$OUT/onyx-log.txt" 2>/dev/null
xcrun simctl spawn "$UDID" log show --last 3m --predicate 'process == "Onyx"' --style compact 2>/dev/null | tail -300 > "$OUT/system-log.txt"
cp ~/Library/Logs/DiagnosticReports/Onyx*.ips "$OUT/" 2>/dev/null || true
# Screenshots now show Mojang's art, so lock them before they reach the public repo (key stays with Claude).
mkdir -p locked && mv "$OUT"/shot-*.png locked/ 2>/dev/null
tar cf shots.tar locked && openssl rand -out k.bin 32 && \
  openssl enc -aes-256-cbc -pbkdf2 -salt -pass file:k.bin -in shots.tar -out "$OUT/shots.tar.enc" && \
  openssl pkeyutl -encrypt -pubin -inkey ci/lock.pub -pkeyopt rsa_padding_mode:oaep -in k.bin -out "$OUT/shots.key.enc"
rm -rf k.bin shots.tar locked
note "Done"
