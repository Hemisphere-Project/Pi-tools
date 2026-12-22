#!/usr/bin/env bash
# reset-desk — desk proof of hostrename/player-reset (pi-tools#t-091). No root, no card, no player.
#
# The real script on a card's tree in a temp folder (PLAYER_RESET_ROOT): what goes, what stays, what is
# refused with nothing touched, a second run, a run cut half way. Not proven here: the player stopped and
# coming back on the mire, a read-only /boot (rorw's rw), the reboot and hostrename after it — a player's to show.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); RESET=$HERE/hostrename/player-reset
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
C=$T/card; B=$C/boot D=$C/data N=$C/etc/NetworkManager
pass=0; failed=0
chk() { local what=$1; shift; if "$@"; then pass=$((pass + 1)); echo "  ok   $what"; else failed=$((failed + 1)); echo "  FAIL $what"; fi; }
not() { ! "$@"; }

card() {   # card NAME [ID]: a player in a show, Wi-Fi sync master, channel « lacroix »
	rm -rf "$C"; mkdir -p "$B/wifi/_disabled" "$D/media/sub dir" "$D/usb" "$N/system-connections" "$N/setnet-pruned" "$C/usr/local/share/pitools"
	printf '#\n# hostrename@player-999\n\thostrename@%s   # the piece\nextendfs\nsetnet\nhplayer2@biennale\nhostrename@old\n' "$1" > "$B/starter.txt"
	[ $# -lt 2 ] || printf "$2" > "$B/id"
	echo mire | tee "$D/media/0_mire.mp4" > "$C/usr/local/share/pitools/0_mire.mp4"
	echo film > "$D/media/1_film.mp4"; echo x > "$D/media/sub dir/-x.wav"; echo h > "$D/media/.hidden"
	echo '{}' > "$D/hplayer2-biennale.cfg"; echo '{}' > "$D/hplayer2.cfg"; echo log > "$D/keep.log"
	for f in eth0-dhcp wint-hotspot wlan0-sync-AP; do
		printf '[connection]\nid=%s\n[wifi]\nssid=synclink-lacroix\npsk=k\n' $f | tee "$B/wifi/$f.nmconnection" > "$N/system-connections/$f.nmconnection"; done
	for f in wlan0-sync-AP wlan0-sync-STA eth0-dhcp eth0-sync-STA; do printf 'id=%s\nssid=synclink-lacroix\npsk=k\n' $f > "$B/wifi/_disabled/$f.nmconnection"; done
	echo old > "$N/setnet-pruned/wlan0-sync-STA.nmconnection"
}
run()  { PLAYER_RESET_ROOT=$C bash "$RESET" "$@" > "$T/out" 2>&1; rc=$?; }
sum()  { (cd "$C" && find . -type f -print0 | sort -z | xargs -0 sha256sum; find . | sort) | sha256sum; }
rc_is() { [ "$rc" = "$1" ]; }
refused() { local w=$1; shift; local a; a=$(sum); run "$@"; chk "$w: refused" rc_is 2; chk "$w: nothing touched" [ "$(sum)" = "$a" ]; }

echo "── the list"
card Lacroix3 '012\n'; a=$(sum); run
chk "no number typed: lists, exit 0" rc_is 0; chk "... and changes nothing" [ "$(sum)" = "$a" ]
chk "... the name, the media, the settings, the network, the channel" sh -c "grep -q 'Lacroix3, back to player-012' '$T/out' && grep -q '3 media.*1_film.mp4' '$T/out' && grep -q 'settings: hplayer2' '$T/out' && grep -q 'wlan0-sync-AP' '$T/out' && grep -q 'channel, back to 1' '$T/out'"

echo "── the reset"
run 12
chk "12 typed for 012: done" rc_is 0
chk "only the mire is left" [ "$(ls -A "$D/media")" = 0_mire.mp4 ]
chk "the saved settings are gone, the rest of /data is not" sh -c "! ls '$D'/hplayer2* >/dev/null 2>&1 && [ -f '$D/keep.log' ]"
chk "/boot/wifi: eth0 and the hotspot only" [ "$(ls "$B/wifi" | tr '\n' ' ')" = "_disabled eth0-dhcp.nmconnection wint-hotspot.nmconnection " ]
chk "the store too, and what setnet had set aside" sh -c "[ \"\$(ls '$N/system-connections' | tr '\n' ' ')\" = 'eth0-dhcp.nmconnection wint-hotspot.nmconnection ' ] && [ -z \"\$(ls '$N/setnet-pruned')\" ]"
chk "the templates stay, on channel 1" sh -c "grep -qx ssid=synclink-1 '$B/wifi/_disabled/wlan0-sync-AP.nmconnection' && grep -qx psk=k '$B/wifi/_disabled/wlan0-sync-STA.nmconnection'"
chk "the hotspot is untouched" grep -qx ssid=synclink-lacroix "$B/wifi/wint-hotspot.nmconnection"
chk "one name, player-012; comments and other lines kept" [ "$(tr '\n' '|' < "$B/starter.txt")" = '#|# hostrename@player-999|hostrename@player-012|extendfs|setnet|hplayer2@biennale|' ]
chk "the number stays" grep -qx 012 "$B/id"
a=$(sum); run 012; chk "run again: nothing left to do" sh -c "[ $rc = 0 ] && ! grep -q 'goes:' '$T/out'"; chk "... and nothing moves" [ "$(sum)" = "$a" ]

echo "── refusals"
card Lacroix3 '012\n'
refused "another player's number" 13
refused "not a number" 012x
refused "an unknown option" 012 --force
card Lacroix3; refused "no number on the card" 012
card Lacroix3 'abc\n'; refused "a damaged number" 012
card Lacroix3 '012\n'; rm "$D/media/0_mire.mp4" "$C/usr/local/share/pitools/0_mire.mp4"; refused "no mire anywhere" 012
card Lacroix3 '012\n'; mkdir -p "$D/usb/wifi"; echo x > "$D/usb/wifi/wlan0-sync-STA.nmconnection"; refused "a stick with a sync profile" 012

echo "── the other cards"
card player-045; run 45; chk "no /boot/id but player-045: 045" sh -c "[ $rc = 0 ] && grep -qx hostrename@player-045 '$B/starter.txt'"; chk "... one name line left" [ "$(grep -c '^[[:space:]]*hostrename@' "$B/starter.txt")" = 1 ]
card player-045 '012\n'; run 12; chk "named player-045, number 012: player-012" grep -qx hostrename@player-012 "$B/starter.txt"
card player-000; run 0; chk "the image's own name: player-000" sh -c "[ $rc = 0 ] && [ \"\$(ls -A '$D/media')\" = 0_mire.mp4 ]"
card Lacroix3 '088\n'; run 88; chk "088 is eighty-eight, not octal" grep -qx hostrename@player-088 "$B/starter.txt"
card Lacroix3 '012\n'; rm "$D/media/0_mire.mp4"; run 12; chk "the mire deleted: back from the image's copy" grep -qx mire "$D/media/0_mire.mp4"
card Lacroix3 '012\n'; echo film > "$D/media/0_mire.mp4"; run 12; chk "another film under the mire's name: the mire again" grep -qx mire "$D/media/0_mire.mp4"
card Lacroix3 '012\n'; rm -r "$C/usr/local/share/pitools"; run 12; chk "an older image, no copy: its own mire kept" sh -c "[ $rc = 0 ] && grep -qx mire '$D/media/0_mire.mp4'"
card Lacroix3 '012\n'; mkdir "$D/media.sync"; echo f > "$D/media.sync/a.mp4"; run 12; chk "a USB copy cut half way does not come back" [ ! -e "$D/media.sync" ]
card Lacroix3 '012\n'; mkdir "$D/media.parked-x"; run 12; chk "media set aside by hand stays, and is said" sh -c "[ -d '$D/media.parked-x' ] && grep -q 'media.parked-x' '$T/out'"
card Lacroix3 '012\n'; rm "$B"/wifi/*.nmconnection; echo x > "$B/wifi/eth0-sync-AP.nmconnection"; run 12
chk "a wired master: eth0-dhcp takes its place" [ "$(ls "$B/wifi" | tr '\n' ' ')" = "_disabled eth0-dhcp.nmconnection " ]
card Lacroix3 '012\n'; rm -r "$B"/wifi/*; echo x > "$B/wifi/eth0-sync-STA.nmconnection"; run 12
chk "... from Pi-tools' own profile on a card with no _disabled/" cmp -s "$B/wifi/eth0-dhcp.nmconnection" "$HERE/network-tools/profiles/eth0-dhcp.nmconnection"
card Lacroix3 '012\n'; printf '[sync]\nrole  = slave\n' > "$B/hplayer2.conf"; run
chk "a sync role in hplayer2.conf: said" grep -q 'still syncs after the reset' "$T/out"
card Lacroix3 '012\n'; sed -i '/hostrename@/d' "$B/starter.txt"; run 12; chk "no name line at all: one is added" grep -qx hostrename@player-012 "$B/starter.txt"

echo "── cut half way"
card Lacroix3 '012\n'; mkdir -p "$C/usr/local/lib/pitools"; echo 'with_rw() { return 1; }' > "$C/usr/local/lib/pitools/with_rw.sh"; run 12
chk "/boot not writable: failed, said" sh -c "[ $rc = 1 ] && grep -q 'FAILED half way' '$T/out'"
chk "... the old name still there: the card does not pass for a reset one" grep -q hostrename@Lacroix3 "$B/starter.txt"
rm -r "$C/usr/local/lib"; run 12; chk "... run again: done" sh -c "[ $rc = 0 ] && grep -qx hostrename@player-012 '$B/starter.txt' && [ ! -e '$B/wifi/wlan0-sync-AP.nmconnection' ]"

echo "reset-desk: $pass ok, $failed failed"
[ "$failed" = 0 ]
