# hdmi-rehandshake

A boot-time oneshot that re-negotiates the HDMI link with the **explicit** mode found in
`config.txt` (`tvservice -e "<CEA|DMT> <mode> <HDMI|DVI>"`), before `starter.service` launches
the player.

## Why

With `hdmi_force_hotplug=1` the firmware drives the link the instant the Pi boots. A TV powered
at the same moment — every venue's morning switch-on — can fail its first evaluation and latch
*"Mode non pris en charge"* on a mode it accepts. Seen on Samsung SyncMasters (CEA 16) and Samsung
28" sets, KARIKIS and LEA fleets, 2026-09-10. The only thing that cleared them was `tvservice -e`
with explicit settings, which powers the output off and on with the mode spelled out. Doing that
once at boot cures the boot path the same way; a TV switched on later negotiates against a stable
signal and needs nothing.

## What it does

- reads `hdmi_group` / `hdmi_mode` from the `[pi3]` block of `/boot/config.txt` (falls back to the
  first global ones), `hdmi_drive=1` → DVI signalling;
- no explicit mode (firmware auto from EDID) → exits 0, touches nothing;
- waits 3 s, `tvservice -e`, wakes the framebuffer (`fbset` depth dance), prints `tvservice -s`.

Cost: one blink of the screen ~3 s into boot. Legacy (dispmanx) display stack only — exits 0
where `tvservice` does not exist.

## v2 — display wait + late pass (KOUAGOU, 2026-09-14)

A TV that powers up *after* the Pi (the venue's morning switch-on) got the boot re-handshake
while it was still absent and latched anyway. The boot pass now waits up to 20 s for the
display to answer on the hotplug line (`--wait N`), asserts the mode, and leaves a marker in
`/run/hdmi-rehandshake.state`. `hdmi-rehandshake-late.timer` fires at +75 s and +150 s: if the
boot pass saw **no** display and one is present now, it re-negotiates and restarts the player
(nothing meaningful was on screen anyway). A display present at boot is never touched again.

## v3 — daytime watcher (2026-09-24)

The boot pass and the late timer are both boot-gated: a display that leaves and comes back
**hours into the day** — a venue powering the set down, a set woken from standby — is still
unreached. `hdmi-rehandshake-watch.timer` polls the same `present()` check v2 uses (`tvservice -n`
… `device_name=`, not the `tvservice -M` hotplug listener this README used to propose here — v2's
field walk proved `-n` sees a screen leave) every 60 s from +180 s after boot, and re-asserts only
on a `nodevice → device` transition. **It never restarts the player** — the late pass's
`systemctl try-restart 'hplayer2@*.service'` is right seconds after boot when nothing has drawn
yet, and wrong at 3 pm on a card nobody is standing next to; a daytime re-assert only re-negotiates
the link.

`tvservice -e` itself powers the output off and on, which can look like its own transition to the
very next poll, so a watch pass never acts twice inside 90 s of its last assert, never more than 3
times in any 10-minute window, and never more than 20 times in one boot (state lives in `/run`, so
the counters reset every reboot) — a set that keeps flapping past that ceiling has a hardware
problem, not a software one. A set that never leaves the hotplug line costs the watcher one poll
every 60 s and nothing else.

## v4 — the watcher re-asserts the mode in use, not config.txt's (17/12)

HPlayer2's auto-refresh switches the link live to the media's rate (CEA 31, 50 Hz, for a 25 fps
file — proven on a player 17/12). The watch pass re-forced `config.txt`'s mode (CEA 16 on the
Biennale golden) when a screen came back, undoing it until the next player start.

Whoever sets the link mode now writes it to **`/run/hdmi-mode`**, one line, the `tvservice -e`
argument then who wrote it:

```
CEA 31 HDMI hplayer2 auto-refresh 25 fps
CEA 16 HDMI hdmi-rehandshake boot
```

Every pass here writes it after its own `tvservice -e`; HPlayer2 (`core/engine/hdmi.py`,
`record_mode`) writes it after a switch. On a `nodevice → device` transition the watch pass
re-asserts that mode **if the returning display offers it** (`tvservice -m <group>` lists it), else
`config.txt`'s: a different screen plugged in gets the card's own mode, never one only the previous
screen took. `/run` is tmpfs, so the line is this boot's; no line (no player, an older HPlayer2) or a
line that is not one = `config.txt`'s mode, as before. Pi-tools reads a file, never HPlayer2. The
boot and late passes keep asserting `config.txt`'s mode (the late pass restarts the player, which
re-picks its own).

Desk proof: `bench/hdmi-rehandshake-desk.sh` (stub `tvservice`, `HDMI_RH_CFG` / `HDMI_RH_RUN`
point the script at a temp `config.txt` and `/run`).
