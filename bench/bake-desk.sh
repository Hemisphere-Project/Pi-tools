#!/usr/bin/env bash
# bake-desk.sh — image/rastaos-bake against a fixture 7.4 tree, from a keyboard (no card, no root).
#
#   bash bench/bake-desk.sh
#
# Builds the 7.4 shapes the bench readout of 13/11 found (stacked anna74 stamps, VERSION 7.0,
# fake-hwclock + rsync + nfs-client wired, DS3231 overlay on, resolv.conf a symlink, the hotspot
# profile in /boot/wifi and the store, _anna74-removed/, no NM scan drop-in (scans re-randomise the
# dongle's MAC), nowde-tools 2.0.3 + 2.0.5, the Anna set on p3 with no mire, starter hplayer2@26-anna
# on bench-01, Anna's 7.4 bake: hostapd@wint + dnsmasq masked, the anna-nowait drop-in and the late
# timer unwired, wint-rejoin, the usbvol patch), plus a git checkout at /opt/Pi-tools one
# commit behind a fixture release tag, runs the recipe offline twice, and checks each defect is gone,
# the checkout sits on the tag with its receipt, and the second run changes nothing. Proves the file
# edits and the converge call, not a boot, a module re-apply or the mire playing.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); BAKE=$HERE/image/rastaos-bake
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root B=$T/boot pass=0 fail=0
ok()  { pass=$((pass+1)); echo "  ok   $*"; }
bad() { fail=$((fail+1)); echo "  FAIL $*"; }
chk() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

mkdir -p "$R"/etc/systemd/system/{multi-user.target.wants,sysinit.target.wants,remote-fs.target.wants} \
         "$R"/etc/cron.hourly "$R"/etc/NetworkManager/system-connections/_anna74-removed \
         "$R"/run/resolvconf "$B"/wifi
S=$R/etc/systemd/system
ln -s /lib/systemd/system/fake-hwclock.service "$S/sysinit.target.wants/fake-hwclock.service"
ln -s /lib/systemd/system/rsync.service "$S/multi-user.target.wants/rsync.service"
ln -s /lib/systemd/system/nfs-client.target "$S/multi-user.target.wants/nfs-client.target"
ln -s /lib/systemd/system/nfs-client.target "$S/remote-fs.target.wants/nfs-client.target"
ln -s /lib/systemd/system/rpi-eeprom-update.service "$S/multi-user.target.wants/rpi-eeprom-update.service"
ln -s /lib/systemd/system/hplayer2@.service "$S/multi-user.target.wants/hplayer2@26-anna.service"
mkdir -p "$S/timers.target.wants"; printf '[Timer]\nOnBootSec=90\n' > "$S/apfix.timer"   # 7.4: Runbooks' field copy
ln -s "$S/apfix.timer" "$S/timers.target.wants/apfix.timer"
# Anna's 7.4 bake (Runbooks anna74.sh) and the 15/09 usbvol patch, as the 20/11 capture holds them;
# network-tools' own mask (hostapd.service) and its template link must come through untouched
mkdir -p "$R/lib/systemd/system" "$R/usr/local/bin" "$S/hdmi-rehandshake.service.d" "$S/audiohub@usb.service.d"
ln -s /dev/null "$S/hostapd@wint.service"; ln -s /dev/null "$S/dnsmasq.service"; ln -s /dev/null "$S/hostapd.service"
ln -s /opt/Pi-tools/network-tools/hostapd@.service "$S/hostapd@.service"
printf '[Install]\nWantedBy=multi-user.target\n' > "$R/lib/systemd/system/dnsmasq.service"
printf '[Service]\nExecStart=\nExecStart=/usr/local/bin/hdmi-rehandshake 3 --wait 0\n' > "$S/hdmi-rehandshake.service.d/anna-nowait.conf"
ln -s /opt/Pi-tools/hdmi-rehandshake/hdmi-rehandshake-late.timer "$S/hdmi-rehandshake-late.timer"
printf '[Service]\nExecStart=/usr/local/bin/wint-rejoin\n' > "$S/wint-rejoin.service"; echo '#!/bin/sh' > "$R/usr/local/bin/wint-rejoin"
ln -s /etc/systemd/system/wint-rejoin.service "$S/multi-user.target.wants/wint-rejoin.service"
printf '[Service]\nType=oneshot\n' > "$S/usbvol.service"; printf '[Timer]\nOnBootSec=30\n' > "$S/usbvol.timer"
ln -s /etc/systemd/system/usbvol.timer "$S/timers.target.wants/usbvol.timer"
printf '[Service]\nExecStartPost=/bin/true\n' > "$S/audiohub@usb.service.d/usbvol.conf"
echo '#!/bin/sh' > "$R/etc/cron.hourly/fake-hwclock"
printf 'P1 2026-09-15: journald volatile\nanna74 2026-11-05: a\nanna74 2026-11-06: b\nanna74 2026-11-07: c\nanna74 2026-11-08: d\nanna74 2026-11-09: e\n' > "$R/etc/rastaos-patches.txt"
echo '7.0 -- bootstraped from bootstrap-raspbian-legacy.sh' > "$B/VERSION"
printf '[pi3]\nhdmi_mode=82\n[all]\ndtoverlay=i2c-rtc,ds3231\ndtparam=audio=on\nforce_turbo=1\n' > "$B/config.txt"
echo 'nameserver 127.0.0.1' > "$R/run/resolvconf/resolv.conf"; ln -s ../run/resolvconf/resolv.conf "$R/etc/resolv.conf"
printf '[main]\nplugins=keyfile\n' > "$R/etc/NetworkManager/NetworkManager.conf"
for f in eth0-dhcp wint-hotspot; do echo "[connection]" > "$B/wifi/$f.nmconnection"; cp "$B/wifi/$f.nmconnection" "$R/etc/NetworkManager/system-connections/"; done
echo psk > "$R/etc/NetworkManager/system-connections/_anna74-removed/wint-hmsphr.nmconnection"
mkdir -p "$R/opt/nowde-tools"
for f in nowde-2.0.3-atoms3.bin nowde-2.0.3-atoms3-bcast.bin nowde-2.0.5-atoms3.bin nowde-2.0.5-atoms3-bcast.bin nowde-ota.py; do
  echo "$f" > "$R/opt/nowde-tools/$f"; done
# p3 as anna74 left it: the Anna set (no mire) + the profile's saved settings; p1's Anna starter + a role file
D=$T/data; mkdir -p "$D/media/sub" "$D/usb"
for f in 1_anna.mp4 2_anna.mp4 sub/x.mp4; do echo "$f" > "$D/media/$f"; done
echo 'volume=80' > "$D/hplayer2-26-anna.cfg"; echo keep > "$D/other.txt"
echo 'the mire' > "$T/mire.mp4"
# …and the pair a pre-t-063 bake appended at its end (bench-01 since 20/11): the next run must remove it
printf '#\n#  Pi-tools starter configuration\n#\nhostrename@bench-01\n## [hplayer2] multimedia player [profile]\n# hplayer2@looper\nhplayer2@26-anna\nsetnet\n\nhostrename@player-000\nhplayer2@auto\n' > "$B/starter.txt"
echo '[player]' > "$B/hplayer2.conf"
echo bench-01 > "$R/etc/hostname"; printf '127.0.0.1\tlocalhost\n127.0.1.1\tbench-01\n' > "$R/etc/hosts"
# the release: a fixture origin with the 7.4 commit and a tagged one after it; the card's checkout on the first
export GIT_AUTHOR_NAME=desk GIT_AUTHOR_EMAIL=desk@localhost GIT_COMMITTER_NAME=desk GIT_COMMITTER_EMAIL=desk@localhost
TAG=rastaos-7.5-desk UP=$T/origin
git init -q "$UP" && echo 7.4 > "$UP/f" && mkdir "$UP/extendfs" && echo '#!/bin/bash' > "$UP/extendfs/extendfs" \
  && echo '[Unit]' > "$UP/extendfs/extendfs.service" && git -C "$UP" add f extendfs && git -C "$UP" commit -qm 7.4
c74=$(git -C "$UP" rev-parse HEAD)
echo 7.5 > "$UP/f" && git -C "$UP" commit -qam 7.5 && git -C "$UP" tag "$TAG" && c75=$(git -C "$UP" rev-parse HEAD)
git clone -q "$UP" "$R/opt/Pi-tools" && git -C "$R/opt/Pi-tools" checkout -q --detach "$c74"
# HPlayer2: 7.4's anna commit (no `auto`), the release tag (bootconf.pick_profile, same uv.lock), and a
# later tag that changes uv.lock (the shipped .venv would be stale)
UPH=$T/hplayer2-origin; mkdir -p "$UPH/core/engine"; git init -q "$UPH"
echo 'def load(): pass' > "$UPH/core/engine/bootconf.py"; echo lock1 > "$UPH/uv.lock"
git -C "$UPH" add -A && git -C "$UPH" commit -qm anna && h74=$(git -C "$UPH" rev-parse HEAD)
printf 'def pick_profile(arg):\n    pass\n' > "$UPH/core/engine/bootconf.py"
git -C "$UPH" commit -qam auto && git -C "$UPH" tag "$TAG" && h75=$(git -C "$UPH" rev-parse HEAD)
echo lock2 > "$UPH/uv.lock"; git -C "$UPH" commit -qam deps && git -C "$UPH" tag rastaos-deps-desk
git clone -q "$UPH" "$R/opt/HPlayer2" && git -C "$R/opt/HPlayer2" checkout -q --detach "$h74"
# seal's inputs: extendfs installed (links into the checkout) but not wired, growpart, bench-01's marker,
# tailnet state, bench history on p3, and root's keys — two kept, the rig key (with options) dropped
mkdir -p "$R/usr/local/bin" "$R/usr/bin" "$R/var/log/journal/abc" "$R/root/.ssh" "$D/var/tailscale" "$D/var/log/journal-export"
ln -s /opt/Pi-tools/extendfs/extendfs "$R/usr/local/bin/extendfs"
ln -s /opt/Pi-tools/extendfs/extendfs.service "$S/extendfs.service"
printf '#!/bin/sh\n' > "$R/usr/bin/growpart"; chmod 755 "$R/usr/bin/growpart"
echo SERIAL-BENCH01 > "$D/var/drive-id"; echo keep > "$D/var/fake-clock"; echo node > "$D/var/tailscale/tailscaled.state"
echo bb > "$D/var/log/blackbox.log"; echo je > "$D/var/log/journal-export/2026-11-13.log"
echo j > "$R/var/log/journal/abc/system.journal"; echo 'wpa_passphrase x' > "$R/root/.bash_history"
mkdir -p "$T/k"; for k in keepa keepb rig; do ssh-keygen -q -t ed25519 -N '' -C "$k" -f "$T/k/$k"; done
{ echo '# root keys'; cat "$T/k/keepa.pub"; printf 'restrict,command="/usr/bin/false" '; cat "$T/k/rig.pub"; cat "$T/k/keepb.pub"; } > "$R/root/.ssh/authorized_keys"
cp "$R/root/.ssh/authorized_keys" "$T/ak.before"
for k in keepa keepb; do ssh-keygen -lf "$T/k/$k.pub" | awk -v k=$k '{print $2, k}'; done > "$T/keys.keep"
echo '# none' > "$T/none.keep"; ssh-keygen -lf "$T/k/rig.pub" | awk '{print "#", $2}' >> "$T/none.keep"
export RASTAOS_ALLOW_NONROOT=1 RASTAOS_LOCK=$T/update.lock    # rastaos-update's own test overrides
# The card's awk is mawk 1.3.3 (1996): no POSIX classes. There `[[:space:]]` silently never matches, and
# this desk's awk has them (pi-tools#t-063). So every awk the bake calls goes through a shim that refuses
# a program naming one: the step then fails here instead of passing here and misfiring on the card.
DESK_AWK=$(command -v awk); export DESK_AWK; mkdir -p "$T/bin" "$T/failbin"
cat > "$T/bin/awk" <<'SHIM'
#!/bin/sh
for a; do case $a in *'[[:'*) echo "awk (bake-desk): a POSIX class — the card's mawk 1.3.3 has none" >&2; exit 2 ;; esac; done
exec "$DESK_AWK" "$@"
SHIM
printf '#!/bin/sh\nexit 2\n' > "$T/failbin/awk"; chmod 755 "$T/bin/awk" "$T/failbin/awk"; export PATH=$T/bin:$PATH

chk "converge without --tag refuses (exit 2)" sh -c "'$BAKE' --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 2 ]"
chk "an unknown tag stops the bake (exit 1)" sh -c "'$BAKE' --tag nope --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and bakes nothing after it" grep -q '^7\.0 -- ' "$B/VERSION"
chk "  …and leaves the checkout" [ "$(git -C "$R/opt/Pi-tools" rev-parse HEAD)" = "$c74" ]
chk "media with no mire anywhere fails (exit 1)" sh -c "'$BAKE' --only media --root '$R' --boot '$B' --data '$D' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and removes nothing" [ -f "$D/media/1_anna.mp4" -a -f "$D/hplayer2-26-anna.cfg" ]
chk "media offline without p3 fails (exit 1)" sh -c "'$BAKE' --only media --mire '$T/mire.mp4' --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ]"
cp "$B/starter.txt" "$T/starter.before"
chk "starter on an HPlayer2 without auto fails (exit 1)" sh -c "'$BAKE' --only starter --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and leaves starter.txt" cmp -s "$B/starter.txt" "$T/starter.before"
chk "hplayer2 to a tag that changes uv.lock fails (exit 1)" sh -c "'$BAKE' --only hplayer2 --tag rastaos-deps-desk --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and leaves HPlayer2 where it was" [ "$(git -C "$R/opt/HPlayer2" rev-parse HEAD)" = "$h74" ]

echo "run 1"; "$BAKE" --tag "$TAG" --root "$R" --boot "$B" --data "$D" --mire "$T/mire.mp4" > "$T/run1.log" 2>&1; rc1=$?; sed 's/^/    /' "$T/run1.log"
chk "run 1 exits 0" [ "$rc1" = 0 ]
chk "checkout on the tag" [ "$(git -C "$R/opt/Pi-tools" rev-parse HEAD)" = "$c75" ]
chk "receipt in the card's /etc names the tag" grep -qx "RASTAOS_TAG=$TAG" "$R/etc/rastaos-release"
chk "receipt says modules not re-run offline" grep -qx 'MODULES=none' "$R/etc/rastaos-release"
chk "rollback point = the 7.4 commit" [ "$(git -C "$R/opt/Pi-tools" rev-parse refs/rastaos/rollback)" = "$c74" ]
chk "nowde 2.0.3 images gone" [ -z "$(ls "$R/opt/nowde-tools" | grep 2.0.3)" ]
chk "nowde 2.0.5 images + tools kept" [ "$(ls "$R/opt/nowde-tools" | tr '\n' ' ')" = "nowde-2.0.5-atoms3-bcast.bin nowde-2.0.5-atoms3.bin nowde-ota.py " ]
chk "one anna74 line, the last one" [ "$(grep -c '^anna74 ' "$R/etc/rastaos-patches.txt")" = 1 ]
chk "the last anna74 line kept" grep -q '^anna74 2026-11-09: e$' "$R/etc/rastaos-patches.txt"
chk "older history kept" grep -q '^P1 2026-09-15' "$R/etc/rastaos-patches.txt"
chk "one rastaos75 line" [ "$(grep -c '^rastaos75 ' "$R/etc/rastaos-patches.txt")" = 1 ]
chk "VERSION says 7.5" grep -q '^7\.5 -- ' "$B/VERSION"
for u in fake-hwclock.service rpi-eeprom-update.service nfs-client.target rsync.service; do
  chk "$u masked" [ "$(readlink "$S/$u")" = /dev/null ]
  chk "$u unwired" [ -z "$(find "$S" -path "*.wants/$u" -o -path "*.requires/$u" | head -1)" ]
done
chk "hplayer2 left wired" [ -L "$S/multi-user.target.wants/hplayer2@26-anna.service" ]
chk "fake-hwclock cron gone" [ ! -e "$R/etc/cron.hourly/fake-hwclock" ]
chk "rtc overlay commented" grep -q '^#dtoverlay=i2c-rtc,ds3231' "$B/config.txt"
chk "no live rtc overlay" sh -c "! grep -qE '^[[:space:]]*dtoverlay=i2c-rtc' '$B/config.txt'"
chk "other config.txt lines intact" grep -qx 'dtparam=audio=on' "$B/config.txt"
chk "turbo commented" grep -q '^#force_turbo=1' "$B/config.txt"
chk "no live force_turbo" sh -c "! grep -qE '^[[:space:]]*force_turbo=1' '$B/config.txt'"
chk "apfix.timer unwired" sh -c "[ ! -e '$R/etc/systemd/system/timers.target.wants/apfix.timer' ]"
chk "apfix units left in place (opt-in)" test -f "$R/etc/systemd/system/apfix.timer"
chk "hostapd@wint unmasked" sh -c "[ ! -e '$S/hostapd@wint.service' ] && [ ! -L '$S/hostapd@wint.service' ]"
chk "  …and left unwired (setnet enables it per AP profile)" [ -z "$(find "$S" -path '*.wants/hostapd@wint.service' | head -1)" ]
chk "dnsmasq unmasked" [ "$(readlink "$S/dnsmasq.service")" != /dev/null ]
chk "  …and wired at boot, to the package's unit" [ "$(readlink "$S/multi-user.target.wants/dnsmasq.service")" = /lib/systemd/system/dnsmasq.service ]
chk "network-tools' own hostapd.service mask kept" [ "$(readlink "$S/hostapd.service")" = /dev/null ]
chk "the hostapd@ template link kept" [ "$(readlink "$S/hostapd@.service")" = /opt/Pi-tools/network-tools/hostapd@.service ]
chk "anna-nowait drop-in gone, with its empty .d" [ ! -e "$S/hdmi-rehandshake.service.d" ]
chk "hdmi-rehandshake-late.timer wired" [ "$(readlink "$S/timers.target.wants/hdmi-rehandshake-late.timer")" = /etc/systemd/system/hdmi-rehandshake-late.timer ]
chk "wint-rejoin gone: link, unit, script" sh -c "[ ! -L '$S/multi-user.target.wants/wint-rejoin.service' ] && [ ! -e '$S/wint-rejoin.service' ] && [ ! -e '$R/usr/local/bin/wint-rejoin' ]"
chk "usbvol gone: timer link, timer, service" sh -c "[ ! -L '$S/timers.target.wants/usbvol.timer' ] && [ ! -e '$S/usbvol.timer' ] && [ ! -e '$S/usbvol.service' ]"
chk "audiohub@usb's usbvol drop-in gone, with its empty .d" [ ! -e "$S/audiohub@usb.service.d" ]
chk "  …each named in run 1" sh -c "[ \"\$(grep -c '^\[bake\]   anna: ' '$T/run1.log')\" = 12 ]"
chk "resolv.conf a real file" [ -f "$R/etc/resolv.conf" -a ! -L "$R/etc/resolv.conf" ]
chk "resolv.conf on 1.1.1.1" grep -qx 'nameserver 1.1.1.1' "$R/etc/resolv.conf"
chk "the old target untouched" grep -q 127.0.0.1 "$R/run/resolvconf/resolv.conf"
chk "NM dns=none" grep -qx 'dns=none' "$R/etc/NetworkManager/conf.d/90-rastaos-dns.conf"
chk "hotspot gone from /boot/wifi" [ ! -e "$B/wifi/wint-hotspot.nmconnection" ]
chk "hotspot gone from the store" [ ! -e "$R/etc/NetworkManager/system-connections/wint-hotspot.nmconnection" ]
chk "eth0-dhcp kept" [ -f "$B/wifi/eth0-dhcp.nmconnection" -a -f "$R/etc/NetworkManager/system-connections/eth0-dhcp.nmconnection" ]
chk "_anna74-removed gone" [ ! -e "$R/etc/NetworkManager/system-connections/_anna74-removed" ]
SCAN=$R/etc/NetworkManager/conf.d/91-rastaos-scan.conf
chk "NM scan drop-in: scans keep the MAC" sh -c "grep -qx '\[device\]' '$SCAN' && grep -qx 'wifi.scan-rand-mac-address=no' '$SCAN'"
chk "  …under [device], its only section" [ "$(grep '^\[' "$SCAN" | tr '\n' ' ')" = "[device] " ]
chk "  …and named in run 1" grep -q 'wifi: NM scans keep the MAC (91-rastaos-scan.conf)' "$T/run1.log"
chk "HPlayer2 on the tag" [ "$(git -C "$R/opt/HPlayer2" rev-parse HEAD)" = "$h75" ]
chk "HPlayer2 rollback point = the anna commit" [ "$(git -C "$R/opt/HPlayer2" rev-parse refs/rastaos/rollback)" = "$h74" ]
chk "media = the mire alone" [ "$(ls -A "$D/media")" = 0_mire.mp4 ]
chk "a copy of the mire on the root, for player-reset" cmp -s "$D/media/0_mire.mp4" "$R/usr/local/share/pitools/0_mire.mp4"
chk "the mire is --mire's file" cmp -s "$T/mire.mp4" "$D/media/0_mire.mp4"
chk "saved player settings gone" [ ! -e "$D/hplayer2-26-anna.cfg" ]
chk "the rest of p3 kept" [ -f "$D/other.txt" -a -d "$D/usb" ]
chk "starter: hostrename@player-000, the only one" [ "$(grep '^hostrename@' "$B/starter.txt")" = hostrename@player-000 ]
chk "starter: hplayer2@auto, the only active player" [ "$(grep -E '^hplayer2@' "$B/starter.txt")" = hplayer2@auto ]
chk "starter: rewritten in place" [ "$(sed -n '4p;7p' "$B/starter.txt" | tr '\n' ' ')" = "hostrename@player-000 hplayer2@auto " ]
chk "starter: the pair a pre-t-063 bake appended is gone" [ "$(sed -n '8,$p' "$B/starter.txt" | tr '\n' '|')" = "setnet||" ]
chk "starter: comments + other services kept" sh -c "grep -qx '# hplayer2@looper' '$B/starter.txt' && grep -qx setnet '$B/starter.txt'"
chk "the role file gone" [ ! -e "$B/hplayer2.conf" ]
chk "/etc/hostname = player-000" grep -qx player-000 "$R/etc/hostname"
chk "/etc/hosts 127.0.1.1 = player-000" grep -qxP '127\.0\.1\.1\tplayer-000' "$R/etc/hosts"

chk "the default run leaves extendfs's marker (seal is explicit)" [ -f "$D/var/drive-id" ]
chk "the default run leaves root's keys" cmp -s "$R/root/.ssh/authorized_keys" "$T/ak.before"

snap() { (cd "$T" && find root boot data -printf '%p %l\n' | sort; cat root/etc/rastaos-patches.txt boot/VERSION boot/config.txt boot/starter.txt root/etc/hosts root/etc/NetworkManager/conf.d/91-rastaos-scan.conf) | sed -E 's/^rastaos75 [0-9-]+/rastaos75 D/'; }
snap > "$T/s1"
# run 2 without --mire: the mire is on the card now, so nothing is asked for and nothing moves
echo "run 2"; "$BAKE" --tag "$TAG" --root "$R" --boot "$B" --data "$D" > "$T/run2.log" 2>&1; rc2=$?; sed 's/^/    /' "$T/run2.log"
chk "run 2 exits 0" [ "$rc2" = 0 ]
chk "run 2 reports 0 changes" grep -q 'done — 0 change(s)' "$T/run2.log"
snap > "$T/s2"; chk "run 2 leaves the tree identical" cmp -s "$T/s1" "$T/s2"
# a card baked by an EARLIER recipe (bench-01 20/11: re-baked at 1c927c4, VERSION kept @ecbe41a):
# the re-bake re-stamps the sha in VERSION and in the stamps line; a different date alone never does
REV=$(git -C "$HERE/image" rev-parse --short HEAD 2>/dev/null || echo unknown)
sed -i -E 's/^(rastaos75 )[0-9-]+:/\12026-11-17:/' "$R/etc/rastaos-patches.txt"
"$BAKE" --only stamps,version --root "$R" --boot "$B" > "$T/date.log" 2>&1
chk "an older date alone re-stamps nothing (exit 0, 0 changes)" sh -c "[ $? = 0 ] && grep -q 'done — 0 change(s)' '$T/date.log'"
sed -i -E 's/@[^ ]+$/@0000000/' "$B/VERSION"
sed -i -E 's/(rastaos-bake@)[^ ]+/\10000000/' "$R/etc/rastaos-patches.txt"
"$BAKE" --only stamps,version --root "$R" --boot "$B" > "$T/rev.log" 2>&1; rcv=$?; sed 's/^/    /' "$T/rev.log"
chk "an older recipe sha is re-stamped (exit 0, 2 changes)" sh -c "[ $rcv = 0 ] && grep -q 'done — 2 change(s)' '$T/rev.log'"
chk "  …VERSION names this recipe" [ "$(cat "$B/VERSION")" = "7.5 -- RastaOS-7.5, baked from a 7.4 card by Pi-tools image/rastaos-bake@$REV" ]
chk "  …the stamps line names it, still one line" sh -c "[ \"\$(grep -c '^rastaos75 ' '$R/etc/rastaos-patches.txt')\" = 1 ] && grep -q '^rastaos75 .*rastaos-bake@$REV ' '$R/etc/rastaos-patches.txt'"
chk "  …and the rest of the stamps kept" sh -c "grep -q '^P1 2026-09-15' '$R/etc/rastaos-patches.txt' && [ \"\$(grep -c '^anna74 ' '$R/etc/rastaos-patches.txt')\" = 1 ]"
"$BAKE" --only stamps,version --root "$R" --boot "$B" > "$T/rev2.log" 2>&1
chk "  …then a second run changes nothing" sh -c "[ $? = 0 ] && grep -q 'done — 0 change(s)' '$T/rev2.log'"
cp "$SCAN" "$T/scan.want"; echo 'wifi.scan-rand-mac-address=yes' >> "$SCAN"     # a drifted hand copy
"$BAKE" --only wifi --root "$R" --boot "$B" > "$T/wifi.log" 2>&1; rcw=$?
chk "a drifted scan drop-in is rewritten (exit 0, 1 change)" sh -c "[ $rcw = 0 ] && grep -q 'done — 1 change(s)' '$T/wifi.log' && cmp -s '$T/scan.want' '$SCAN'"
rm -rf "$R/etc/NetworkManager/conf.d"
chk "--only wifi writes the drop-in with no conf.d yet" sh -c "'$BAKE' --only wifi --root '$R' --boot '$B' >/dev/null 2>&1 && cmp -s '$T/scan.want' '$SCAN'"
mkdir -p "$R/etc/NetworkManager/conf.d"; printf '[main]\ndns=none\n' > "$R/etc/NetworkManager/conf.d/90-rastaos-dns.conf"
cp "$B/starter.txt" "$T/starter.before"
chk "starter whose awk fails fails (exit 1)" sh -c "PATH='$T/failbin':\$PATH '$BAKE' --only starter --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and leaves starter.txt (never empties it)" cmp -s "$B/starter.txt" "$T/starter.before"

SEAL=("$BAKE" --only seal --root "$R" --boot "$B" --data "$D")
chk "seal on the running card refuses (exit 2)" sh -c "'$BAKE' --only seal 2>&1 | grep -q 'never on the running card'; '$BAKE' --only seal >/dev/null 2>&1; [ \$? = 2 ]"
chk "seal with no kept key present fails (exit 1)" sh -c "$(printf '%q ' "${SEAL[@]}") --keys '$T/none.keep' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and changes nothing" sh -c "cmp -s '$R/root/.ssh/authorized_keys' '$T/ak.before' && [ -f '$D/var/drive-id' -a -f '$D/var/log/blackbox.log' ]"
mv "$R/usr/bin/growpart" "$T/growpart"
chk "seal without growpart fails (exit 1)" sh -c "$(printf '%q ' "${SEAL[@]}") --keys '$T/keys.keep' >/dev/null 2>&1; [ \$? = 1 ]"
chk "  …and changes nothing" sh -c "cmp -s '$R/root/.ssh/authorized_keys' '$T/ak.before' && [ -f '$D/var/drive-id' ]"
mv "$T/growpart" "$R/usr/bin/growpart"
ln -sfn /dev/null "$S/dnsmasq.service"; ln -s /dev/null "$S/hostapd@wlan0.service"   # a unit setnet starts, masked
chk "seal on an image masking setnet's units fails (exit 1)" sh -c "$(printf '%q ' "${SEAL[@]}") --keys '$T/keys.keep' > '$T/sealmask.log' 2>&1; [ \$? = 1 ]"
chk "  …names both units" sh -c "grep -q 'masks dnsmasq.service hostapd@wlan0.service, which setnet starts' '$T/sealmask.log'"
chk "  …and changes nothing" sh -c "cmp -s '$R/root/.ssh/authorized_keys' '$T/ak.before' && [ -f '$D/var/drive-id' ]"
"$BAKE" --only anna --root "$R" --boot "$B" > "$T/anna.log" 2>&1; rca=$?
chk "--only anna unmasks both (exit 0, 2 changes)" sh -c "[ $rca = 0 ] && grep -q 'done — 2 change(s)' '$T/anna.log'"
# setnet's own systemctl enable/restart/start calls, read from the tree: each must match SETNET_UNITS
SU=$(sed -n 's/^SETNET_UNITS="\(.*\)"$/\1/p' "$BAKE")
chk "SETNET_UNITS is set in the bake" [ -n "$SU" ]
for u in $(grep -oE 'systemctl (enable|restart|start) [A-Za-z0-9@{}._-]+' "$HERE/network-tools/setnet" | cut -d' ' -f3 | sort -u); do
  u=${u//\{iface\}/wlan0}; case $u in *.*) ;; *) u=$u.service ;; esac
  hit=0; for g in $SU; do case $u in $g) hit=1 ;; esac; done
  chk "setnet starts $u — SETNET_UNITS covers it" [ "$hit" = 1 ]
done
echo 073 > "$B/id"   # the bench card was numbered: the image must not be (pi-tools#t-090)
echo "seal"; "${SEAL[@]}" --keys "$T/keys.keep" > "$T/seal1.log" 2>&1; rcs=$?; sed 's/^/    /' "$T/seal1.log"
chk "seal exits 0" [ "$rcs" = 0 ]
chk "extendfs marker gone" [ ! -e "$D/var/drive-id" ]
chk "extendfs.service wired" [ "$(readlink "$S/multi-user.target.wants/extendfs.service")" = /etc/systemd/system/extendfs.service ]
chk "the two kept keys stay" sh -c "grep -qF \"\$(cut -d' ' -f2 '$T/k/keepa.pub')\" '$R/root/.ssh/authorized_keys' && grep -qF \"\$(cut -d' ' -f2 '$T/k/keepb.pub')\" '$R/root/.ssh/authorized_keys'"
chk "the rig key is gone" sh -c "! grep -qF \"\$(cut -d' ' -f2 '$T/k/rig.pub')\" '$R/root/.ssh/authorized_keys'"
chk "  …and named in the output" grep -q 'key dropped.*rig' "$T/seal1.log"
chk "comment lines kept" grep -qx '# root keys' "$R/root/.ssh/authorized_keys"
chk "tailscale state emptied, dir kept" sh -c "[ -d '$D/var/tailscale' ] && [ -z \"\$(ls -A '$D/var/tailscale')\" ]"
chk "p3 logs emptied" [ -z "$(ls -A "$D/var/log")" ]
chk "the rest of p3's var kept" [ -f "$D/var/fake-clock" ]
chk "root journal emptied" [ -z "$(ls -A "$R/var/log/journal")" ]
chk "root's bash history gone" [ ! -e "$R/root/.bash_history" ]
chk "no fixed number left on the image (/boot/id)" [ ! -e "$B/id" ]
chk "the media untouched by seal" [ "$(ls -A "$D/media")" = 0_mire.mp4 ]
"${SEAL[@]}" --keys "$T/keys.keep" > "$T/seal2.log" 2>&1
chk "seal run 2 exits 0, 0 changes" sh -c "[ $? = 0 ] && grep -q 'done — 0 change(s)' '$T/seal2.log'"
chk "the repo keep-list is fingerprint lines" sh -c "grep -v '^#' '$HERE/image/authorized-keys.keep' | grep -vqE '^SHA256:[A-Za-z0-9+/]{43} ' && exit 1 || exit 0"

chk "--only rejects an unknown step" sh -c "! '$BAKE' --root '$R' --boot '$B' --only nope >/dev/null 2>&1"
chk "--root without config.txt refuses (exit 2)" sh -c "'$BAKE' --root '$R' --boot '$T/none' >/dev/null 2>&1; [ \$? = 2 ]"
chk "--list names the steps" sh -c "'$BAKE' --list | grep -qx wifi"
chk "--nowde with no such image fails, removes nothing" sh -c "'$BAKE' --only nowde --nowde 9.9 --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ] && ls '$R/opt/nowde-tools' | grep -q 2.0.5"

# --nowde-from: a Nowde release tree goes in first, then the prune keeps that one version (rastaos 25/11).
# The tree is a git clone and must BE the release (nowde#t-055 → pi-tools#t-068): this history replays
# Nowde's of 25/11 — « release 2.4.0 » (0611cd8, tag v2.4.0), then #t-053's fix (08d136c) touching only
# src/, which was main the day 7.5 was to be baked: it read as 2.4.0 and carried 2.4.0's images.
NW="$T/nowde"; mkdir -p "$NW/src" "$NW/bin" "$NW/tools"
ng() { git -C "$NW" -c user.name=bake-desk -c user.email=bake-desk@localhost -c commit.gpgsign=false \
         -c tag.gpgsign=false -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
nw() { "$BAKE" --only nowde --nowde "$1" --nowde-from "${2:-$NW}" --root "$R" --boot "$B" > "$T/nw.log" 2>&1; }
refused() { [ "$1" = 1 ] && ! ls "$R/opt/nowde-tools" | grep -q 'nowde-2\.4'; }   # exit 1, no 2.4 image
git init -q "$NW"
echo '#define NOWDE_VERSION "2.4.0"' > "$NW/src/nowde_config.h"; echo '// 2.4.0' > "$NW/src/nowde.cpp"
echo '[env:atoms3]' > "$NW/platformio.ini"
for b in atoms3 atoms3-lr esp32-s3-devkitc-1 atoms3-master; do echo "img $b 2.4.0" > "$NW/bin/firmware-$b.bin"; done
for f in nowde-cli.py nowde_sysex.py; do echo "# $f" > "$NW/tools/$f"; done
ng add -A; ng commit -m 'release 2.4.0'; ng tag -a v2.4.0 -m 'Nowde 2.4.0'
echo '// a slave still on "-" takes its first layer' >> "$NW/src/nowde.cpp"; ng commit -am '2.4: the never-layered slave fix'
chk "the fixture: main one source commit past v2.4.0, bin/ untouched" \
  [ "$(git -C "$NW" rev-list --count v2.4.0..HEAD):$(git -C "$NW" diff --name-only v2.4.0 HEAD -- bin)" = "1:" ]
chk "--nowde-from at another version installs nothing (exit 1)" sh -c "'$BAKE' --only nowde --nowde 2.4.1 --nowde-from '$NW' --root '$R' --boot '$B' >/dev/null 2>&1; [ \$? = 1 ] && ! ls '$R/opt/nowde-tools' | grep -q 2.4"
nw 2.4.0; rc=$?
chk "25/11: main past its release, read as 2.4.0, is refused (exit 1), nothing installed" refused "$rc"
chk "  …the refusal: not at tag v2.4.0, check it out or cut a release" grep -q 'not at its tag v2.4.0 .*git checkout v2.4.0; .*cut a release' "$T/nw.log"
# the same code tagged as a release with no rebuild: NOWDE_VERSION bumped and tagged, bin/ still 2.4.0's
sed -i.bak 's/2\.4\.0/2.4.1/' "$NW/src/nowde_config.h"; rm -f "$NW/src/nowde_config.h.bak"
ng commit -am '2.4.1'; ng tag -a v2.4.1 -m 'Nowde 2.4.1'
nw 2.4.1; rc=$?
chk "a tag on source newer than its bin/ is refused (exit 1), nothing installed" refused "$rc"
chk "  …the refusal: bin/ older than its source, rebuild" grep -q "v2.4.1's bin/ is older than its source .*rebuild bin/" "$T/nw.log"
# the cure: NOWDE_VERSION bumped, then bin/ rebuilt from that source in a later commit, tagged there
sed -i.bak 's/2\.4\.1/2.4.2/' "$NW/src/nowde_config.h"; rm -f "$NW/src/nowde_config.h.bak"
ng commit -m 'NOWDE_VERSION 2.4.2' -- src/nowde_config.h
for b in atoms3 atoms3-lr esp32-s3-devkitc-1; do echo "img $b 2.4.2" > "$NW/bin/firmware-$b.bin"; done
ng commit -am 'release 2.4.2 — bin/ built from this source'
nw 2.4.2; rc=$?
chk "untagged: 2.4.2 before its v2.4.2 tag is refused (exit 1), nothing installed" refused "$rc"
chk "  …the refusal names the missing tag" grep -q 'has no tag v2.4.2 .*git fetch --tags' "$T/nw.log"
ng tag -a v2.4.2 -m 'Nowde 2.4.2'
echo 'img atoms3 rebuilt here' > "$NW/bin/firmware-atoms3.bin"; nw 2.4.2; rc=$?; ng checkout -- bin
chk "at its tag, an image changed in the tree is refused (exit 1), nothing installed" refused "$rc"
chk "  …the refusal names the file" grep -q "bin/firmware-atoms3.bin is not v2.4.2's" "$T/nw.log"
cp -R "$NW" "$T/nowde-copy"; rm -rf "$T/nowde-copy/.git"; nw 2.4.2 "$T/nowde-copy"; rc=$?
chk "a copied tree with no .git is refused (exit 1), nothing installed" refused "$rc"
chk "  …the refusal says it is not a git clone" grep -q 'is not a git clone' "$T/nw.log"
GIT_TEST_ASSUME_DIFFERENT_OWNER=1 nw 2.4.2; rc=$?   # git ≥ 2.35.2 then sees another user's repo: the bake as root
chk "at its tag, bin/ committed after its source: installed — even from another user's clone" [ "$rc" = 0 ]
chk "  …its images, the tag's bytes" [ "$(cat "$R/opt/nowde-tools/nowde-2.4.2-atoms3.bin")" = 'img atoms3 2.4.2' ]
ng checkout -q v2.4.0
chk "--nowde-from installs the release, prunes the rest" sh -c "'$BAKE' --only nowde --nowde 2.4.0 --nowde-from '$NW' --root '$R' --boot '$B' >/dev/null 2>&1"
chk "  …the release's three images, named by board" [ "$(ls "$R/opt/nowde-tools" | grep '\.bin$' | tr '\n' ' ')" = "nowde-2.4.0-atoms3-lr.bin nowde-2.4.0-atoms3.bin nowde-2.4.0-esp32-s3-devkitc-1.bin " ]
chk "  …its CLI beside them, executable; older field scripts kept" sh -c "[ -x '$R/opt/nowde-tools/nowde-cli.py' ] && [ -f '$R/opt/nowde-tools/nowde_sysex.py' ] && [ -f '$R/opt/nowde-tools/nowde-ota.py' ]"
chk "  …a second run changes nothing" sh -c "'$BAKE' --only nowde --nowde 2.4.0 --nowde-from '$NW' --root '$R' --boot '$B' 2>&1 | grep -q '0 change'"

echo "bake-desk: $pass ok, $fail failed"
[ "$fail" = 0 ]
