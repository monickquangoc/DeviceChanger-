#!/bin/sh
# verify_hook.sh - run as root on the iPhone.
# Checks whether DCPTweak.dylib is actually mapped inside lockdownd/usbmuxd.

DYLIB=/var/jb/Library/MobileSubstrate/DynamicLibraries/DCPTweak.dylib
PLIST=/var/jb/Library/MobileSubstrate/DynamicLibraries/DCPTweak.plist

echo "== dylib =="
ls -l "$DYLIB" 2>/dev/null || echo "MISSING dylib"
echo "== entitlements (ldid -e) =="
ldid -e "$DYLIB" 2>/dev/null | head -n 40
echo "== filter plist =="
cat "$PLIST" 2>/dev/null

echo
echo "== processes =="
ps -A -o pid,comm 2>/dev/null | grep -E 'lockdownd|usbmuxd|SpringBoard' | grep -v grep

PID=$(ps -A -o pid,comm 2>/dev/null | awk '/[l]ockdownd/{print $1}' | head -n 1)
echo "lockdownd pid: ${PID:-none}"

if [ -n "$PID" ]; then
    echo
    echo "== mapped images (vmmap) =="
    if command -v vmmap >/dev/null 2>&1; then
        vmmap "$PID" 2>/dev/null | grep -iE 'DCPTweak|substrate|ellekit|hooker' \
            || echo "NOT FOUND: dylib is NOT mapped in lockdownd"
    else
        echo "vmmap not available; use frida (see frida_lockdownd.js)"
    fi
fi

echo
echo "== daemon status =="
launchctl list 2>/dev/null | grep -i dcpdaemon
ls -l /var/jb/usr/libexec/DCPDaemon 2>/dev/null

echo
echo "== config =="
plutil -p /var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist 2>/dev/null

echo
echo "== LastWipe =="
plutil -p /var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist 2>/dev/null | grep LastWipe
