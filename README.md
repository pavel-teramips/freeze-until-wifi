# Connect first, then wake the apps: freeze-until-Wi-Fi

> **Status: design note.** Reviewed on paper, not yet field-tested on real
> hardware. The mechanism is built entirely from documented, production-safe
> primitives (see [Prior art](#prior-art)), but treat the scripts as a recipe,
> not a package. A field report will replace this banner once we've run it
> through real suspend/resume cycles — including the café case.

Open your laptop lid. Wi-Fi takes three seconds to come back — driver resume,
reassociation, DHCP, DNS. Your apps take zero. They thaw instantly, run their
one connectivity check into a dead network, and greet you with a stale
*"You are offline"* banner that won't go away until you poke them.

The ordering everyone actually wants is: **network first, then apps.**
Here's why no OS gives you that, and a ~25-line trick that gets you exactly
it — at least on the networks you care about.

## Why the kernel can't order this

Suspend freezes all of userspace atomically, and resume thaws it the same
way. There is no per-process ordering knob, and there can't be one:
reconnecting Wi-Fi *is userspace work*. wpa_supplicant reassociates,
NetworkManager runs DHCP — for the network to come back, userspace must
already be running. "Thaw the network stack first, apps later" is not a
boot-style dependency the kernel can express.

(`network-online.target`? Boot only. Irrelevant to resume.)

The *proper* fix is app-side: listen to logind's `PrepareForSleep` D-Bus
signal and NetworkManager's connectivity-state changes, recheck when the
network actually returns. Browsers do this. The app annoying you doesn't,
and you can't recompile it before your next coffee.

## The trick: keep the app frozen until *your* Wi-Fi is back

The kernel already has the primitive: the cgroup freezer. A frozen cgroup
stays frozen across suspend/resume — the kernel deliberately skips it at thaw
time, and has since the container-freezer patches of 2008. And on a modern
desktop every app you launch lives in its own systemd scope, hence its own
cgroup. `systemctl freeze` / `systemctl thaw` is per-app process cryonics,
already installed on your machine.

Since systemd v256 your whole session is *already* frozen during sleep —
systemd just thaws it unconditionally on resume. This trick is one twist on
that: **make the thaw conditional on connectivity.**

Three pieces:

### 1. Freeze before suspend — [`freeze-until-wifi.sh`](freeze-until-wifi.sh)

Goes in `/usr/lib/systemd/system-sleep/`; systemd runs it with `pre` on the
way down and `post` on the way up.

Freezing *before* suspend, not after resume, matters: a post-resume hook
races the thawed app — it gets a few hundred milliseconds to run its doomed
connectivity check before you catch it. Pre-suspend freeze is deterministic:
the app never experiences the gap at all.

### 2. Thaw when your network reports up — [`50-thaw-on-home-wifi`](50-thaw-on-home-wifi)

Goes in `/etc/NetworkManager/dispatcher.d/`. NetworkManager invokes it on
every connection event with the profile name in `$CONNECTION_ID`; it matches
your SSID and thaws the parked scopes. From the app's point of view the
network never dropped: it was mid-request when the lid closed, and it
completes that request when the lid opens.

### 3. The fallback you must not skip

The `post` branch of the sleep hook arms a transient timer that thaws
everything ~45 s after resume *regardless*. This is not optional. Scope the
thaw to your home SSID and forget the fallback, then open the laptop at a
café: your SSID never appears, and your app is frozen until reboot. The
timeout means the trick degrades gracefully — perfect ordering on your
network, stock behavior everywhere else. (The dispatcher disarms the timer
when it does the thaw itself.)

## Install

```sh
# 1. Edit USER_NAME, SCOPE_GLOB (and CONNECTION in the dispatcher) in both files.
#    Find your app's scope:   systemctl --user list-units 'app-*.scope'
sudo install -m 755 freeze-until-wifi.sh /usr/lib/systemd/system-sleep/
sudo install -m 755 -o root 50-thaw-on-home-wifi /etc/NetworkManager/dispatcher.d/
```

Requires systemd ≥ 248 (`--machine=user@` addressing of the user manager)
and NetworkManager. `systemctl freeze`/`thaw` accept the glob directly.

## Caveats

- **Freeze leaf apps only.** Not the compositor, not pipewire, not xdg
  portals. One misbehaving chat client, not your session.
- **Time still jumps.** Suspend stops `CLOCK_MONOTONIC`; the app will still
  see a discontinuity at thaw. The difference is the network is *up* when it
  looks.
- **Watchdogs.** An app with a heartbeat sidecar may complain about its
  frozen sibling. Test yours.
- **systemd v256 session freeze** operates on `session-*.scope` while this
  targets `app-*.scope`; they should compose, but verify on your distro.

## The other 90% solution

If the reconnect gap itself annoys you more than any single app: switch
wpa_supplicant for iwd (markedly faster reassociation) and let NetworkManager
cache DHCP leases. Get the gap under a second and the whole problem becomes
cosmetic. The freeze trick is for the apps that sulk even then.

## Prior art

Every ingredient is documented; the combination apparently isn't (searched
July 2026 — found nothing):

- [cgroup freezer](https://www.kernel.org/doc/html/latest/admin-guide/cgroup-v1/freezer-subsystem.html) —
  the kernel primitive.
- [Container Freezer: skip frozen cgroups during PM resume (LKML, 2008)](https://lkml.iu.edu/hypermail/linux/kernel/0808.0/0010.html) —
  frozen cgroups deliberately stay frozen across suspend/resume; the
  load-bearing assumption here.
- [systemd-sleep](https://www.freedesktop.org/software/systemd/man/latest/systemd-sleep.html) —
  the `pre`/`post` hook directory.
- systemd v256+ freezes user sessions during sleep
  ([systemd#33083](https://github.com/systemd/systemd/issues/33083)) — same
  mechanism, unconditional thaw; evidence the freeze is production-safe.
- [NetworkManager dispatcher](https://networkmanager.dev/docs/api/latest/NetworkManager-dispatcher.html) —
  the "your network is actually up" trigger.

---

*Written together with Claude (Fable 5). Suspend responsibly.*
