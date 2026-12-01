#!/bin/sh
# preflight.sh - fail fast on bad escapes / wrong bundle ids before Theos build.
fail=0

for f in Tweak.xm RootViewController.m AppDelegate.m main.m DCPDaemon.m; do
    [ -f "$f" ] || continue
    if grep -n '\\\[' "$f" >/dev/null 2>&1; then
        echo "ERROR: invalid escape '\\[' in $f"
        grep -n '\\\[' "$f"
        fail=1
    fi
    if grep -n '\\\]' "$f" >/dev/null 2>&1; then
        echo "ERROR: invalid escape '\\]' in $f"
        grep -n '\\\]' "$f"
        fail=1
    fi
done

if ! grep -q 'com.shopee.vn' DCPTweak.plist; then
    echo "ERROR: DCPTweak.plist missing com.shopee.vn"
    fail=1
fi
if ! grep -q 'com.bee.ios' DCPTweak.plist; then
    echo "ERROR: DCPTweak.plist missing com.bee.ios"
    fail=1
fi
if ! grep -q 'lockdownd' DCPTweak.plist; then
    echo "ERROR: DCPTweak.plist missing lockdownd executable filter"
    fail=1
fi

if [ "$fail" -eq 0 ]; then
    echo "preflight OK"
fi
exit $fail
