# blackbox — flight recorder for a player

Born 2026-09-17 (Biennale 2026): wall players went black every couple of hours and came back when
a phone joined their hotspot; garden players lost sync one evening and their hotspots went stale —
and nothing could be read after the fact. The journal lived on tmpfs (`/var/log` is a bind of
`/tmp` on the rorw layout) and vanished at every reboot, so even the power-cycle boots that
mattered were gone. Two pieces, both under `/data/var/log`, both capped.

**pi-tools#t-048 (2026-09-24):** `journal-export`'s 10-minute chunk and the archived blackbox
lines now go to `flightbox` — a raw ring-buffer partition, no filesystem, no `/data` write in
normal operation — instead of the `/data/var/log/journal-export` and `blackbox.log` files
described below. Those files are the FALLBACK: any box without a flightbox ring (no p4 and no
`flightbox reserve` yet, or a card whose flightbox self-disabled this boot) keeps writing them
exactly as before. See `flightbox/README.md`.

**pi-tools#t-053 (v4, from the MBA garden's 29/09 card set):** nothing scheduled writes the card
unless `diag` is armed — the blackbox archive, the journal export, the anomaly dumps and the
fake-clock save alike. The gates sit inside the scripts and `ExecStart`, never in `ExecCondition=`:
RastaOS 7.3 runs systemd 241, which ignores that key (it arrived in 243), so the 28/09 fleet set
ran ungated and the `diag` countdown never moved. `journal-export` streams through `/run` instead
of a bash variable (one OOM-killed the garden's W1 after a seek storm). Per hourly run it exports
the newest 15 000 entries and 4 MB at most, and 24 MB a day at most, counted from what it wrote
itself, not from a file it inherited. Dumps are capped at 1 MB. The cursor and the day count live
in `/run` and go with the RAM journal at a reboot. At a clean shutdown,
`journal-export-stop.service` runs the same two parts once more (`journal-export stop`, same gate,
no armed hour counted), so a reboot no longer loses the hour since the last run (pi-tools#t-077,
7.5.1); a power cut still costs up to that hour. Fallback files are pruned, but never today's.
On systemd 241, `journalctl --after-cursor -n N` keeps the *oldest* N entries, so a run that hits
the cap re-reads the journal's tail. Two guards on `blackbox` for writers nobody has met yet:
every minute, at ≥ 90 % of `/tmp`, each regular file over 20 MB is truncated and logged
(`tmp-guard:`); once per boot, `blackbox-runcap.service` caps the `/run` tmpfs at 160 MB (shrink
only; a refusal is logged and the boot goes on). Desk test: `bash bench/journal-export-desk.sh`
(part B needs root or `sudo -n` for a private `/tmp` and `/run`).

## 1. Persistent journal (`journal-persist.service` + `journald.conf.d/blackbox.conf`)

`/data/var/log/journal` is bound over `/var/log/journal` before `systemd-journal-flush`, and
journald runs with `Storage=persistent`. Budget: 500 MB max, 1 GB kept free on `/data`, 16 MB
files, compressed, synced once a minute, no time-based retention (the first file of a boot has
the fake-clock head time of early boot, and a time vacuum deletes exactly the boot's first minutes) (SD wear: negligible; a crash loses
at most a minute). Noisy units are rate-limited at 1000 messages per 30 s. Sizing: a quiet
master writes ~2 MB/day, a Nowde slave with its servo lines ~15–20 MB/day, so 500 MB is about a
month for a slave, half a year for a master.

What it buys: the previous boots (the one the venue power-cycled), hostapd/NetworkManager/dnsmasq/
kernel/hplayer2 history across days, wallclock drift windows and zyre link events for a whole run.
**Read it by time range, not by boot index**: `journalctl --since '2026-09-16 19:00' --until
'2026-09-16 20:30' -u hplayer2@biennale`. `journalctl --list-boots` / `-b -1` show only the current
boot here — every boot's first entries carry fake-clock timestamps (2019 / the last saved date)
until the RTC or datesync sets the clock, and that breaks journalctl's boot chain (W3, 2026-09-17,
one reboot later: 1 boot listed, 774 entries of the previous boot readable by `--since`). A power
cut leaves the active file dirty (`.journal~`); it stays readable.

## 2. State log (`blackbox.timer`, one line per minute)

`/data/var/log/blackbox.log`, self-rotated at 8 MB × 3 (32 MB ceiling, about six weeks). Every
field is `key=value`, so one `grep` answers "what did X do at 19:31":

```
2026-09-17 13:49:22 up=1096m hp=active/0 media=01_We_are_the_Weaversfinal_0 pos=221.4 adv=y hw=None drop=None sched=off,1011111,11:00-18:00 vol=50 node=master slaves=5 locked=5 coarse=0 age=1083ms rx=00099C:2,98A91C:2,996CD4:2,99B52C:2,99E008:2 hello=0 msync=0 cc=0 servo=0 jump=0 link=0 rtc=-1s usb=0.00dB jack=2.94dB ap=1 hostapd=active ps=on assoc=0 conn=0 apst=0 apfix=0 kwifi=0 kusb=0 disp=HDMIDMT82 dev=n pwr=1 thr=0x0 t=42.9 load=0.34 free=595M tmp=2% sync=- drift=- ev=0
```

| group | fields | meaning |
|---|---|---|
| player | `hp=active/N` `media` `pos` `adv` `hw` `drop` | HPlayer2 active/restarts; mpv's file, position, and whether it ADVANCED over 1.2 s (`y` / `STALL` frozen / `idle` stopped / `noipc` mpv gone); hw decode, dropped frames |
| schedule | `sched=on|off,days,open-close` `vol` | what the profile's cfg says the player should be doing |
| **nowde** | `node=…` | **asked from the node itself** over MIDI (`nowde-probe.py`, HPlayer2's own 1 s query, no side effect): a master answers `node=master slaves=N locked=N coarse=N age=<oldest slave heard, ms> rx=<mac6>:<quality>,…`; a slave answers `node=slave sq=0|1|2 up=<node uptime> boot=<reset reason> lr=0|1 v=…`, and from firmware 2.0.5 `lost=0|1 stream=<ms since the last MEDIA_SYNC it accepted>|16s+ wdog=<radio-watchdog restarts since power-on>` before `v=` — `sq=2` says the clock is locked, `stream=` says it still hears the master's position (`16s+` = nothing for ≥ 16.4 s, or never); an older node prints no tail; `node=dead` = nothing in 3 s, the USB/MIDI link is gone or the node hung (what a freewheel looks like from the Pi); `node=none` = no node here |
| nowde/HPlayer2 | `hello` `msync` `cc` `servo` `jump` `link` | this minute in HPlayer2's log: HELLOs heard (a slave gets one per keepalive — 0 for minutes = it hears nothing), MEDIA_SYNC state changes (master), CC#100 receptions (slave), servo corrections `timedelay=` and JUMPs (slave outside its ±25 ms dead zone), link warnings |
| clock | `rtc=±Ns` | RTC minus system clock; `none` = no RTC; a dead cell shows as a wild delta after a power cut |
| sound | `usb=<dB>` `jack=<dB>` | USB card level (a reboot used to lose it) and the jack |
| hotspot | `ap` `hostapd` `ps` `assoc` `conn` `apst` `apfix` `kwifi` | stations now, hostapd active, power save on the AP interface, and this minute: association attempts, completed connects, AP-ENABLED events, apfix restarts, kernel wifi-driver lines. **A stale AP reads `ap=0` for hours, then `assoc>0 conn=0` while someone tries to join** — or nothing at all in hostapd while the laptop sees the SSID, which means frames never reached it (firmware-level hang) |
| usb | `kusb` `urb` `kmiss` `usbfix` | USB bus events this minute; `urb status` errors in the last 60 s (ring buffer, fresh lines only) (a stalled node endpoint loops at ~7000/s — W6 2026-09-17: 3.4 M kernel messages dropped in 8 min, tmpfs full, hostapd blind, HPlayer2 freewheeling); times journald reported dropping kernel messages this minute; usbfix (Pi-side USB-link watchdog) resets this minute |
| display | `disp` `dev` `pwr` | mode, device on the hotplug line, display power (video walls) |
| VideoCore | `vc=yuvN/pxXM` | mpv's video layers on the dispmanx display (`vcgencmd dispmanx_list`: 1 while a video plays, 0 = black output with mpv alive) and the HDMI pixel clock in MHz (0 = output stopped). The two sensors the black-screen case lacked (CONTAINER, 2026-09-17) |
| system | `thr` `t` `load` `free` `tmp` `run` `tasks` `spawn` | throttling flags, temperature, load, RAM, `/tmp` use (= `/var/log` on rorw) and `/run` use (journald's RAM, this log; capped at 160 MB since v4), and threads. **`free` is MemAvailable, not MemFree** — what a new allocation can get, cache discounted; on a player with a warm page cache the two differ by hundreds of MB, so read it as headroom. `tasks` = the HPlayer2 unit's live thread count (`TasksMax` is 1803); **`spawn` = threads and processes created system-wide THIS MINUTE** (per-minute delta of `/proc/stat`'s `processes`, which counts every `fork` and `clone`) |
| zyre | `sync` `drift` | sync interface address and signal; last wallclock drift window (video walls) |
| events | `ev` | stop/play/lock-out/crash/traceback/empty-playlist lines this minute |

`blackbox tail 30` prints the last lines; `blackbox last` prints the last line one field per row.

Reading a **black-screen** episode: find the minute `adv` left `y` and what `disp`/`dev`/`pwr`/`ev`
did; then the journal of that minute. Reading a **desync**: on the master, `slaves`/`locked` and
`age` (who fell out of the table and when); on a slave, `sq` (2 → 1/0) and `hello` (12 → 0 =
node silent) at the same minute as `servo`/`jump`. Reading a **stale hotspot**: `ap` stayed 0 and
`assoc`/`conn` show the failed joins; put it next to `node`/`sq` of the same minute to see whether
the wifi hang and the sync loss are one event or two. Reading a **`can't start new thread`**: look
at `spawn`, not `tasks` — kouagou02/03 raised it 11× and 10× in bursts of six a minute at a flat 26
threads, so the count said "healthy" throughout while a `threading.Timer` per log line was burning
hundreds of threads a second (HPlayer2 `24288eb`, 2026-09-21). `free` of the same minute says
whether it was headroom instead. (The sample line above was captured 2026-09-17 and predates both
fields.)

## Install / cost

`install.sh` (Pi-tools installer, `script = yes`) links the units, drops the journald budget,
enables both; effective at the next boot. `install.sh --now` starts on a running player without
losing the current boot's journal: on rorw journald has been writing to `/var/log/journal/<mid>`
on the tmpfs since boot, and a bind over it would only *hide* those files (journalctl goes blind,
journald keeps writing to hidden inodes), so `--now` copies them to `/data` first, unlinks the
tmpfs copy, binds, then restarts journald — the fdstore keeps every service's stdout stream across
that restart (HPlayer2 included); the copied file is rotated into an archive and a fresh one
continues on `/data`. The conf.d budget applies from that restart.
CPU: ~4 s per minute at nice 10 on a Pi 3B+ (three `journalctl --since -60s` reads, one mpv IPC
read, one node probe of 0.8 s). Storage: ≤ 532 MB on `/data`, never below 1 GB free.
