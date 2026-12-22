#!/usr/bin/env bash
# number-desk — desk proof of a card's fixed number, /boot/id (pi-tools#t-090). No root, no card, no player.
#
#   H  hostrename, the real script with /boot and /etc moved to a temp folder and systemctl, hostnamectl,
#      setnet and logger recorded: who gets a number and when it is written, the hostname and the hotspot
#      name it makes, a card without one named as before
#   S  the burn station's stamp (station, lib-station.sh and testburn's rule): the number beside the name
#   W  webconf's NAME panel: the number shown beside the name, the name field still the starter's own
#
# The golden's seal is proven in bench/bake-desk.sh, the station's whole run in bench/postop/sdhub-sim.
# Not proven here: the hotspot's name seen from a phone, and a read-only /boot (rorw's rw) — a player's to show.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; failed=0
chk() { local what=$1; shift; if "$@"; then pass=$((pass + 1)); echo "  ok   $what"; else failed=$((failed + 1)); echo "  FAIL $what"; fi; }

# ── H. hostrename ───────────────────────────────────────────────────
mkdir -p "$T/bin"
for c in systemctl setnet logger sync; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/sh\necho "$2" > "%s/etc/hostname"\n' "$T" > "$T/bin/hostnamectl"
chmod +x "$T/bin"/*
sed -e "s#/usr/local/lib/pitools/with_rw.sh#$T/with_rw.sh#g" -e "s#/boot/firmware#$T/nofirmware#g" \
    -e "s#echo /boot)#echo $T/boot)#" -e "s#/etc/#$T/etc/#g" "$HERE/hostrename/hostrename" > "$T/hostrename"
echo 'with_rw() { ( eval "$1" ); }' > "$T/with_rw.sh"
chk "H  the test copy touches no real path" sh -c "! grep -vE '^[[:space:]]*#' '$T/hostrename' | sed 's#$T##g' | grep -qE '(^|[^A-Za-z])/(boot|etc)/?[^ ]*.*(>|sed -i)' "

card() {   # card <starter line> [id content]: a fresh p1 + /etc, hostname player-000
    rm -rf "$T/boot" "$T/etc"; mkdir -p "$T/boot/wifi/_disabled" "$T/etc"
    printf '#\n# hostrename@player-999\n%s\nhplayer2@auto\n' "$1" > "$T/boot/starter.txt"
    [ $# -gt 1 ] && printf "$2" > "$T/boot/id"
    echo player-000 > "$T/etc/hostname"; printf '127.0.1.1\tplayer-000\n' > "$T/etc/hosts"
    printf '[wifi]\nssid=player-000\n' | tee "$T/boot/wifi/wint-hotspot.nmconnection" > "$T/boot/wifi/_disabled/wint-hotspot.nmconnection"
}
run()  { PATH="$T/bin:$PATH" bash "$T/hostrename" "$@" > "$T/log" 2>&1; }
is()   { [ "$(cat "$T/etc/hostname")" = "$1" ] && grep -qx "ssid=${2:-$1}" "$T/boot/wifi/wint-hotspot.nmconnection" \
         && grep -qx "ssid=${2:-$1}" "$T/boot/wifi/_disabled/wint-hotspot.nmconnection" && grep -qxP "127.0.1.1\t$1" "$T/etc/hosts"; }
id_is() { [ "$(cat "$T/boot/id" 2>/dev/null)" = "$1" ]; }

card hostrename@player-012 '012\n'; run player-012
chk "H1 player-012, number 012: player-012 everywhere" is player-012
card hostrename@Lacroix3 '012\n'; run Lacroix3
chk "H2 Lacroix3, number 012: Lacroix3-012, hostname and hotspot" is Lacroix3-012
run Lacroix3; chk "H2 ... the next boot changes nothing" sh -c "grep -q 'already set as Lacroix3-012' '$T/log'"
card hostrename@Lacroix3-012 '012\n'; run Lacroix3-012
chk "H3 a name typed with its number: not doubled" is Lacroix3-012
card hostrename@player-045 '012\n'; run player-045
chk "H4 renamed player-045: the number stays 012" is player-045-012; chk "H4 ... in the file too" id_is 012
card '  hostrename@player-073   # stuck on the box'; run player-073
chk "H5 no /boot/id, player-073: 073 written, name unchanged" is player-073; chk "H5 ... the file says 073" id_is 073
chk "H5 ... nothing left beside it" [ ! -e "$T/boot/id.tmp" ]
sed -i 's/hostrename@player-073/hostrename@Kouagou/' "$T/boot/starter.txt"; run Kouagou
chk "H5 ... then renamed: Kouagou-073" is Kouagou-073
card hostrename@player-073; echo player-073 > "$T/etc/hostname"; run player-073
chk "H6 a player already up as player-073 gets its number too" id_is 073
card hostrename@player-000; run player-000
chk "H7 player-000 (the image's name): no number" [ ! -e "$T/boot/id" ]
card hostrename@Lacroix3; run Lacroix3
chk "H8 no number and none in the name: named as before" is Lacroix3; chk "H8 ... no file" [ ! -e "$T/boot/id" ]
card hostrename@Lacroix3; run player-045
chk "H9 a name typed by hand gives no number" [ ! -e "$T/boot/id" ]
card hostrename@player-012 ''; run player-012
chk "H10 emptied by a power cut: written again" id_is 012
card hostrename@Lacroix3 'abc\n'; run Lacroix3
chk "H11 not a number: ignored, kept, said" sh -c "[ \"\$(cat '$T/etc/hostname')\" = Lacroix3 ] && grep -q abc '$T/boot/id' && grep -q WARN '$T/log'"
card hostrename@Lacroix3 ' 7 \r\n'; run Lacroix3
chk "H12 « 7 » with a Windows line end: 007" is Lacroix3-007
card hostrename@Lacroix3 '088\n'; run Lacroix3
chk "H13 088 is eighty-eight, not octal" is Lacroix3-088
long=garden-of-the-old-arsenal-north-w; card "hostrename@$long" '012\n'; run "$long"
chk "H14 a 33-character name: hotspot cut to 32, number kept" is "$long-012" garden-of-the-old-arsenal-no-012
long=$(printf 'a%.0s' {1..63}); card "hostrename@$long" '012\n'; run "$long"
chk "H15 a 63-character name: hostname still 63, number kept" [ "$(cat "$T/etc/hostname")" = "${long:0:59}-012" ]

# ── S. the station's stamp ──────────────────────────────────────────
stamp() {   # stamp <station|lib-station.sh> <NEWNAME> <starter name>: the real stamp_name, p1 already a folder
    rm -rf "$T/run"; mkdir -p "$T/run/mnt-X/boot"; echo "hostrename@$3" > "$T/run/mnt-X/boot/starter.txt"
    ( RUN=$T/run ID=X SERIAL=X NEWNAME=$2 NAME_RES=""
      dev_of() { echo sdz; }; dev_now() { echo sdz; }; hw_dev() { echo "/dev/$1"; }
      for f in udevadm blockdev mount umount sleep sync hw_settle hw_blockdev hw_mount hw_umount; do eval "$f() { :; }"; done
      eval "$(sed -n '/^stamp_name() {/,/^}/p' "$HERE/bench/postop/$1")"
      stamp_name; echo "$? $NAME_RES" ) > "$T/stamp" 2>&1
}
for s in station lib-station.sh; do
    stamp $s player-069 player-000
    chk "S  $s: player-069 stamped with 069" sh -c "grep -qx '0 player-069' '$T/stamp' && grep -qx hostrename@player-069 '$T/run/mnt-X/boot/starter.txt' && grep -qx 069 '$T/run/mnt-X/boot/id'"
    stamp $s player-000 player-000
    chk "S  $s: no number given: no /boot/id" sh -c "grep -qx '0 generic' '$T/stamp' && [ ! -e '$T/run/mnt-X/boot/id' ]"
    stamp $s player-069 Lacroix3
    chk "S  $s: a name it could not set: said, no /boot/id" sh -c "grep -qx '1 NAME-NOT-SET' '$T/stamp' && [ ! -e '$T/run/mnt-X/boot/id' ]"
done
chk "S  lib-station.sh was cut from this station" grep -qx "LIB_STATION_CUT=$(sha256sum < "$HERE/bench/postop/station" | cut -c1-64)" "$HERE/bench/postop/lib-station.sh"

# ── W. webconf's NAME panel ─────────────────────────────────────────
if command -v node >/dev/null; then
    mkdir -p "$T/w/settings"; cp "$HERE/webconf/settings/00-name.js" "$T/w/settings/"
    echo "const r = require('$HERE/webconf/utils.js');
module.exports = Object.assign({}, r, { bootPath: (...p) => require('path').join('$T/boot', ...p) });" > "$T/w/utils.js"
    panel() { node -e "const e = require('$T/w/settings/00-name.js').elements.hostname; $1" 2>&1; }
    # the panel reads the first hostrename@ line, commented or not (webconf's own rule): drop the fixture's comment
    wcard() { card "$@"; sed -i '/^# hostrename@/d' "$T/boot/starter.txt"; }
    wcard hostrename@Lacroix3 '012\n'
    chk "W1 the number beside the name, the name without it" [ "$(panel 'console.log(e.value(), /N° <b>012<.b>/.test(e.legend()))')" = "Lacroix3 true" ]
    panel "e.apply('Tapuaki')"
    chk "W2 a Save writes the name and leaves the number" sh -c "grep -qx hostrename@Tapuaki '$T/boot/starter.txt' && grep -qx 012 '$T/boot/id'"
    wcard hostrename@Lacroix3; chk "W3 no number: the panel as before" [ "$(panel 'console.log(e.legend())')" = '<br /><br />' ]
    wcard hostrename@Lacroix3 '<b>\n'; chk "W4 not a number: not shown" [ "$(panel 'console.log(e.legend())')" = '<br /><br />' ]
else echo "  --   W skipped: no node here"; fi

echo "number-desk: $pass ok, $failed failed"
[ "$failed" = 0 ]
