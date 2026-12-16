#!/bin/bash
set -u
mkdir -p diagnostics
{
 echo '=== System / graphical session ==='
 sw_vers; uname -m; csrutil status; stat -f '%Su' /dev/console
 system_profiler SPDisplaysDataType
 pgrep -x WindowServer || true
 pgrep -if 'FoxxDesk.app/Contents/MacOS/' || true
 echo '=== Network ==='
 netstat -an | grep -E '\.(21115|21116|21117|21118|21119)[[:space:]]' || true
 echo '=== TCC events ==='
 log show --last 5m --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS[c] "FoxxDesk"' | tail -80 || true
 echo '=== Config file names (not contents) ==='
 for dir in "$HOME/Library/Application Support/FoxxDesk" "$HOME/Library/Preferences"; do
   find "$dir" -maxdepth 2 -iname '*foxxdesk*' -print 2>/dev/null || true
 done
} 2>&1 | tee diagnostics/system.txt
