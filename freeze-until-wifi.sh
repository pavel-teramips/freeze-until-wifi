#!/bin/sh
# freeze-until-wifi — park chosen apps across suspend so they never see the
# dead no-network window after resume. The NetworkManager dispatcher script
# (50-thaw-on-home-wifi) thaws them when the right SSID is actually back;
# the fallback timer armed here thaws them regardless, so an app can never
# stay frozen just because you opened the laptop somewhere else.
#
# Install: /usr/lib/systemd/system-sleep/freeze-until-wifi.sh  (chmod +x)
# Runs as root; talks to the user's systemd instance via --machine.
# Requires systemd >= 248 (for `--machine=user@` user-manager addressing).

USER_NAME=pavel

# Which apps to park. Find yours: systemctl --user list-units 'app-*.scope'
# systemctl freeze/thaw accept glob patterns directly.
SCOPE_GLOB='app-*Offender*.scope'

# Cafe fallback: thaw unconditionally this many seconds after resume if the
# home SSID never showed up. Do NOT remove — without it a laptop opened on a
# foreign network keeps the apps frozen forever.
FALLBACK_SEC=45

case "$1" in
pre)
    # Freeze BEFORE suspend, not after resume: a post-resume freeze races the
    # thawed app, which gets a moment to run its doomed connectivity check.
    # Pre-suspend is deterministic — the app never experiences the gap.
    systemctl --user --machine="${USER_NAME}@" freeze "$SCOPE_GLOB" 2>/dev/null
    ;;
post)
    systemd-run --machine="${USER_NAME}@" --user --collect \
        --unit=freeze-until-wifi-fallback --on-active="$FALLBACK_SEC" \
        systemctl --user thaw "$SCOPE_GLOB" 2>/dev/null
    ;;
esac

exit 0
