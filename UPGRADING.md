# Upgrading a running device (Pi-tools, branch 2026)

How to roll the Phase 0/1 improvements onto an **already-deployed** machine. Most
of it is a `git pull` (most modules are symlinked from `/opt/Pi-tools` —
`usbfix` and `linkwatch` are the exception, see §1), but some changes need a
service restart, and **one class — rorw's fstab boot-safety — is NOT applied
by a pull** and needs the complementary step in §3.

> On a rorw box the root filesystem is read-only, so wrap everything in `rw` … `ro`.
> A fresh **golden-image build runs `setup.sh` and bakes all of this in** — the
> steps here are only for upgrading machines in the field without a reflash.

---

## 1. Standard deploy (all devices)

```bash
rw                                                    # rorw boxes only
git -C /opt/Pi-tools fetch
git -C /opt/Pi-tools checkout 2026                    # only if on another branch
git -C /opt/Pi-tools pull --ff-only
systemctl daemon-reload                               # pick up changed unit files

# restart ONLY the services this device actually runs:
command -v audiohub >/dev/null && audiohub apply      # sequential restart; applies KillMode=mixed
systemctl is-enabled webconf 2>/dev/null   && systemctl restart webconf
systemctl is-active  synczinc@peer 2>/dev/null && systemctl restart synczinc@peer
systemctl is-active  synczinc@master 2>/dev/null && systemctl restart synczinc@master
setnet                                                # optional: re-apply wifi profiles now

ro                                                    # rorw boxes only
```

### ⚠️ Restart EVERY unit whose script changed — not the one you tested

If `ro` refuses to take after a pull, this is why, every time.

Modules are symlinked out of `/opt/Pi-tools`, so a `git pull` **replaces the file a
running unit is executing**. The old inode is unlinked but stays open as long as that
process lives — and an unlinked-but-open file is enough on its own to pin the mount
read-write. There is **no write fd anywhere**, which is what makes this look
unexplainable: nothing is writing, and the remount still fails.

**`usbfix` and `linkwatch` are the exception**: their `install.sh` `install -m 755`s
the script into `/usr/local/sbin/` instead of symlinking it, so on those two a
`git pull` alone never touches what `ExecStart=` runs — the inode-pinning problem
above does not apply, but neither does the fix. Re-run `install.sh` after pulling on
these two, or you're testing against a stale copy.

Seen on player-000 (2026-09-04): after a pull, `audiohub@jack` / `audiohub@hdmi` were
still running the *previous* `audiohub-fwd`. `ro` retried its five attempts and gave
up, and `ro-assert` then failed the same way on every timer tick — a venue box left
silently writable, with nothing to blame.

The comment in §1 is right about *which device*; this is about *which units on it*.
Restart **all** the units whose script the pull touched, including the ones you were
not testing:

```bash
git -C /opt/Pi-tools diff --name-only HEAD@{1} HEAD   # what the pull actually changed
```

For audiohub that means `audiohub apply` — it restarts all three forwarders (`jack`,
`hdmi`, `usb`) sequentially, where `systemctl restart audiohub@hdmi` alone leaves the
other two holding the old inode.

Still busy after restarting everything? Look for unlinked files, not for a writer:

```bash
lsof +L1 /        # open files with link count 0 — the ones pinning the mount
fuser -vm /       # everything holding / (also in rorw/ro, commented out)
```

### ⚠️ Hotfixing a single file directly — skipping `git pull`

Field-proven deploying to 39 live players, 2026-09-21
(`notes/2026-09-21-blackbox-v3b-linkwatch-v2-fleet-day-rules.md` §3) — none of this
was in the repo before:

- **Never `cp` a new version over a script path a running bash may still be
  reading.** bash executes a script incrementally by byte offset; overwriting it
  in place lets a long-running shell resume mid-read into different text. Write
  the new version alongside as `<name>.new`, then `mv`/`ln -sfn` it into place —
  the rename is atomic and any process still running keeps the old
  (now-unlinked) inode until it exits.
- **Respect what `install.sh` actually wired — don't assume the symlink shape
  above.** A staging pass that drops a real file over `/usr/local/bin/audiohub-fwd`
  (a symlink into the module tree) silently detaches the box from the tree, and
  the next `git pull` updates code nothing runs. Check `install.sh` first — see
  the `usbfix`/`linkwatch` exception just above.
- **Detach anything that restarts hostapd.** `setnet` (§1) cycles the AP your own
  ssh session may be riding on — run it under `nohup` when you're connected
  through the box's own hotspot, or the restart kills the shell running the
  command mid-way.

## 2. What each change needs to go live

| Change (commit) | Activation |
|---|---|
| **setnet** additive-only (`b02cb89`) | `git pull` — live on next run; run `setnet` to apply now |
| **hostrename** boot-dir (`89cef86`) | `git pull` — live on next `hostrename` call |
| **hostrename** fixed number `/boot/id` (pi-tools#t-090) | `git pull` — a card named `player-NNN` writes its number at the next boot; `systemctl restart webconf` to show it |
| **hostrename** `player-reset` (pi-tools#t-091) | a new command: `rastaos-update <tag>` links it; after a plain `git pull`, `ln -s /opt/Pi-tools/hostrename/player-reset /usr/local/bin/` under `rw` |
| **extendfs** identity-reset (`775ea56`) | `git pull` + `daemon-reload` — runs at next boot (oneshot) |
| **webconf** Bookworm fix (`89cef86`) | `git pull` + `systemctl restart webconf` |
| **audiohub** stop-safety (`2043626`) | `git pull` + `daemon-reload` + `audiohub apply` |
| **synczinc** rework (`6db3d98`) | `git pull` + `daemon-reload` + restart `synczinc@…` |
| installer / config / `setup.sh` / bootstraps (`812d13e`, `a3d1e7a`, …) | **no live effect** — only future installs / the golden image |
| ⚠️ **rorw fstab boot-safety** (`4d67909`) | **NOT applied by pull — see §3** |

## 3. rorw complementary fix (IMPORTANT — apply on already-installed rorw boxes)

A running rorw device already has its `/etc/fstab` from a *previous* install; a
`git pull` updates `rorw/install.sh` but never re-runs it. Apply the boot-safety
(the `nofail` that stops a corrupt/absent `/data` from dropping the box into an
emergency shell, plus the x86 GRUB-recordfail fix) **in place** — idempotent, safe
to re-run:

```bash
rw                                                    # rorw boxes only

# 3a. Add nofail (+ device-timeout) to /data and every /data-sourced bind.
sed -i -E '/[[:space:]]\/data[[:space:]]/{/nofail/!s/(defaults)([[:space:]])/\1,nofail,x-systemd.device-timeout=10s\2/}' /etc/fstab
sed -i -E '/^\/data\//{/bind/{/nofail/!s/(bind)/\1,nofail/}}' /etc/fstab
systemctl daemon-reload

# 3b. x86 only: neutralize GRUB recordfail (headless boxes hang at the menu after
#     an unclean boot otherwise). No-op on Raspberry Pi (no /etc/default/grub).
if [ -f /etc/default/grub ]; then
  if grep -q '^GRUB_RECORDFAIL_TIMEOUT=' /etc/default/grub; then
    sed -i 's/^GRUB_RECORDFAIL_TIMEOUT=.*/GRUB_RECORDFAIL_TIMEOUT=2/' /etc/default/grub
  else
    echo 'GRUB_RECORDFAIL_TIMEOUT=2' >> /etc/default/grub
  fi
  update-grub
fi

ro                                                    # rorw boxes only
```

The `nofail` change takes full effect on the **next reboot** (it governs how
`/data` mounts at boot). Verify with `findmnt /data` and `grep /data /etc/fstab`.

**snapd (Ubuntu only):** the seed fix (`cp` snapd's content before binding
`/data/var/snapd` over it) can't be safely retrofitted in place — a box already
running the old empty bind has already lost the seeded snaps. If a deployed Ubuntu
box uses snapd, **reflash from the new image** rather than patching. Pi boxes are
unaffected (no snapd). NVMe-partition detection (`p3`) is likewise install-time
only — a device that already booted is fine.

## 4. Golden image

Nothing special: the next image build runs `sudo ./setup.sh`, which applies every
Phase 0/1 change (install path, unattended-first, boot-safety, additive Wi-Fi,
audiohub/synczinc/extendfs fixes) from scratch. Use this path for the rorw fstab
and snapd changes — no in-place patching needed on a freshly imaged card.

## 5. Post-deploy verification

- audiohub: `systemctl status 'audiohub@*'` all active; **needs a reboot-torture
  bench-test on player-000 before 02/09** (the KillMode fix is intent-aligned but
  not yet hardware-validated — see the hub inbox note / `hplayer2#t-031`).
- Wi-Fi: `setnet` prints "additive" behavior; a stray empty `wifi/` no longer wipes
  profiles; check `/boot/firmware/wifi/_legacy/` after any conflicting update.
- rorw: `findmnt /data` shows `nofail`; a test unclean boot still reaches multi-user.
- rorw, after any pull: `ro` prints `=> RO ok!`. If it retries and fails instead, a
  unit you did not restart is still holding a deleted script — see §1.

## 6. Phase 2 & 3 — one-time steps on an already-deployed box

The standard `git pull` + `daemon-reload` + restart (§1) covers the code, but
these phases add a few things a plain pull can't apply. On a rorw box, wrap in
`rw` … `ro`.

```bash
rw                                                    # rorw boxes only
git -C /opt/Pi-tools pull --ff-only
systemctl daemon-reload

# Phase 2a — systemd hygiene: restart the services whose units changed
for s in webconf filebrother rtpmidi bluetooth-pi tailscale-start; do
    systemctl is-enabled "$s" >/dev/null 2>&1 && systemctl restart "$s"
done
systemctl is-active 'synczinc@*' >/dev/null 2>&1 && systemctl restart 'synczinc@*'

# Phase 2c — time: enable the new datesync timer (installer does this on a build)
systemctl enable --now datesync.timer

# Phase 2d — extendfs growpart needs cloud-guest-utils (installer pulls it on a build)
apt-get install -y cloud-guest-utils

# Phase 3 — filebrother now needs avahi-utils; restart it under the new launcher
apt-get install -y avahi-utils
systemctl is-enabled filebrother >/dev/null 2>&1 && systemctl restart filebrother

# Phase 3 — 3615-disco retired (folded into webconf /disco). If a box ever ran it:
systemctl disable --now 3615-disco 2>/dev/null; systemctl mask 3615-disco 2>/dev/null

ro                                                    # rorw boxes only
```

Notes:
- Phase 2b (rorw `ro`/`rw` reference count) is live on the pull — no restart. `ro -f`
  force-resets a leaked count; the count is on tmpfs so it clears at boot anyway.
- Phase 2a/2e installer-engine changes only affect future `setup.sh` runs — no
  effect on a running box, which is fine.
- Golden image: none of the above is needed — a fresh `setup.sh` build bakes it all
  in (the datesync timer, cloud-guest-utils, avahi-utils, the retirement).
