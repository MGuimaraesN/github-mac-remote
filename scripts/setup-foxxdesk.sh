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
# Match upstream direct launch, but use the actual console GUI domain.
console_user=$(stat -f '%Su' /dev/console)
if [[ "$console_user" != "$(id -un)" ]]; then
    echo "::error::Runner user does not own the graphical console: $console_user"
    exit 1
fi
uid=$(id -u)
launchctl print "gui/$uid" >/dev/null || { echo '::error::No GUI session'; exit 1; }
# Match the original RustDesk setup: attempt TCC grants before launch.
# Use named columns because recent macOS versions have additional fields.
# No SIP changes; report failures instead of claiming authorization.
[[ "$bundle" =~ ^[A-Za-z0-9.-]+$ ]] || { echo 'Invalid bundle ID'; exit 1; }
requirement=$(codesign -dr - /Applications/FoxxDesk.app 2>&1 | sed -n 's/^designated => //p')
if [[ -n "$requirement" ]] && csreq -r "$requirement" -b "$work/requirement.bin"; then
    csblob="X'$(xxd -p "$work/requirement.bin" | tr -d '\n')'"
else
    csblob=NULL
fi
for service in kTCCServiceAccessibility kTCCServiceScreenCapture; do
    db='/Library/Application Support/com.apple.TCC/TCC.db'
    if [[ "$service" == kTCCServiceScreenCapture ]]; then
        db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
    fi
    echo "Attempting $service for $bundle"
    sql="INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,indirect_object_identifier,flags,last_modified) VALUES ('$service','$bundle',0,2,4,1,$csblob,'UNUSED',0,$(date +%s));"
    if sudo -n sqlite3 -bail "$db" "$sql"; then
        echo "TCC database write succeeded for $service; effective permission still requires testing."
    else
        echo "::warning::TCC write blocked for $service; manual authorization may be required."
    fi
done
# Keep the display awake during QA.
caffeinate -dimsu -t 21600 >/dev/null 2>&1 &
launchctl asuser "$uid" "$bin" >/tmp/foxxdesk-launch.log 2>&1 &
sleep 10
if ! pgrep -if 'FoxxDesk.app/Contents/MacOS/' >/dev/null; then
    launchctl asuser "$uid" open -a /Applications/FoxxDesk.app
    sleep 10
fi
pgrep -ifl 'FoxxDesk.app/Contents/MacOS/' || { echo '::error::FoxxDesk process not found'; exit 1; }
echo '=== GUI screen capture diagnostic ==='
if launchctl asuser "$uid" screencapture -x "$work/screen.png" && [[ -s "$work/screen.png" ]]; then
    echo 'Runner capture succeeded; FoxxDesk still needs its own authorization.'
else
    echo '::warning::Runner screen capture failed.'
fi
echo 'Authorize FoxxDesk in System Settings > Privacy & Security > Screen & System Audio Recording and Accessibility, then restart FoxxDesk if requested.'
# Do not open System Settings over the test application automatically.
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
