#!/bin/bash
set -euo pipefail
: "${DMG_URL:?Missing DMG URL}"
: "${DMG_SHA256:?Missing SHA-256}"
: "${FOXXDESK_TEST_PASSWORD:?Configure repository secret FOXXDESK_TEST_PASSWORD}"
[[ ${#FOXXDESK_TEST_PASSWORD} -ge 16 ]] || { echo 'Use a password of at least 16 characters'; exit 1; }
DMG_SHA256=${DMG_SHA256#sha256:}
[[ "$DMG_URL" == https://* ]] || { echo "Invalid HTTPS URL"; exit 1; }
[[ "$DMG_SHA256" =~ ^[[:xdigit:]]{64}$ ]] || { echo "Invalid SHA-256"; exit 1; }
sw_vers
uname -m
work=$(mktemp -d)
mount="$work/mount"
mkdir "$mount"
cleanup() { hdiutil detach "$mount" >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT
curl --fail --location --proto '=https' --proto-redir '=https' --retry 3 "$DMG_URL" -o "$work/app.dmg"
printf '%s  %s\n' "$DMG_SHA256" "$work/app.dmg" | shasum -a 256 -c -
hdiutil attach "$work/app.dmg" -readonly -nobrowse -mountpoint "$mount"
app=$(find "$mount" -maxdepth 2 -type d -iname 'FoxxDesk.app' -print -quit)
[[ -n "$app" ]] || { echo 'FoxxDesk.app not found'; exit 1; }
plist="$app/Contents/Info.plist"
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
echo "Bundle: $bundle"
archs=$(lipo -archs "$app/Contents/MacOS/$exe")
[[ " $archs " == *" $(uname -m) "* ]] || { echo "Architecture mismatch: $archs"; exit 1; }
sudo ditto "$app" /Applications/FoxxDesk.app
bin="/Applications/FoxxDesk.app/Contents/MacOS/$exe"
echo "Console user: $(stat -f '%Su' /dev/console)"
system_profiler SPDisplaysDataType
# Launch in the existing graphical session, as in the upstream workflow.
open -a /Applications/FoxxDesk.app
sleep 10
if ! pgrep -if 'FoxxDesk.app/Contents/MacOS/' >/dev/null; then
    "$bin" >/tmp/foxxdesk-launch.log 2>&1 &
    sleep 10
fi
pgrep -ifl 'FoxxDesk.app/Contents/MacOS/' || { echo 'FoxxDesk process not found'; exit 1; }
echo 'Screen capture and Accessibility must be authorized in System Settings for FoxxDesk.'
if screencapture -x "$work/screen.png"; then
    echo 'Runner screen capture succeeded (does not prove FoxxDesk permission).'
else
    echo 'Runner screen capture failed; inspect graphical session and privacy permissions.'
fi
# Bound CLI calls; upstream-compatible flags must be validated on the actual build.
python3 - "$bin" <<'PY'
import os, subprocess, sys, re
binary=sys.argv[1]
try:
    result=subprocess.run([binary,'--get-id'],capture_output=True,text=True,timeout=25)
    ids=re.findall(r'^\s*(\d{6,16})\s*$',result.stdout,re.M)
    if result.returncode or not ids: raise RuntimeError('No valid ID returned')
    p=subprocess.run(['sudo','-n',binary,'--password',os.environ['FOXXDESK_TEST_PASSWORD']],capture_output=True,text=True,timeout=25)
    if p.returncode or 'done' not in (p.stdout+p.stderr).lower(): raise RuntimeError('Password configuration not confirmed')
    print('FoxxDesk ID:',ids[-1])
    print('Password: configured temporary credential')
    print('Verify server registration and macOS privacy permissions manually.')
except (RuntimeError,subprocess.TimeoutExpired) as e:
    print('CLI setup failed:',e,file=sys.stderr); sys.exit(1)
PY
