#!/bin/bash
# Desk test for hdmi-rehandshake's mode ledger (pi-tools#t-081) — no Pi, no display, no root.
#   bash bench/hdmi-rehandshake-desk.sh
# Runs the real script against a temp config.txt and a temp /run (HDMI_RH_CFG, HDMI_RH_RUN), with a
# stub `tvservice` on PATH: -d writes an EDID only while the test says a display is plugged, -m
# lists the modes the test gives the display, -e records what was asserted. fbset and systemctl
# are recorded too.
#   N1  every pass that asserts writes the ledger line (<group> <mode> <signal> <who>)
#   N2  a display that returns gets the mode last set — HPlayer2's CEA 31 — not config.txt's 16
#   N3  ... unless the returning display does not offer it: config.txt's
#   N4  no ledger (no player, an older one) or a line that is not one: config.txt's, as before v4
#   N5  the watch pass's limits still hold after a re-assert from the ledger (suppression window)
# What a green does NOT prove: what the firmware does with `tvservice -e CEA 31` on a returning
# screen, whether `tvservice -m` lists the new screen's modes or the boot one's, whether mpv keeps
# its picture. One real player with a 25 fps file and a cable pulled is the bench's.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
RH="$HERE/hdmi-rehandshake/hdmi-rehandshake"
pass=0; fail=0
check() { if eval "$2"; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/tvservice" <<'SH'
#!/bin/bash
# stub: state lives in $STUB (plugged = a display answers, modes = what -m lists)
case "$1" in
  -d) [ -f "$STUB/plugged" ] && head -c 256 /dev/zero > "$2" && echo "Written 256 bytes to $2" || echo "Nothing written!" ;;
  -m) echo "Group $2 has N modes:"; for x in $(cat "$STUB/modes" 2>/dev/null); do
        [ "$x" = 31 ] && echo "  (prefer) mode $x: 1920x1080 @ 50Hz 16:9, clock:148MHz progressive" \
                      || echo "           mode $x: 1920x1080 @ 60Hz 16:9, clock:148MHz progressive"; done ;;
  -e) echo "$2" >> "$STUB/asserted"; echo "Powering on HDMI with explicit settings ($2)" ;;
  -s) echo "state 0x12000a [HDMI CEA (16) RGB lim 16:9], 1920x1080 @ 60.00Hz, progressive" ;;
  -n) echo "device_name=VSC-VA2261" ;;
esac
exit 0
SH
printf '#!/bin/sh\nexit 0\n' > "$T/bin/fbset"
printf '#!/bin/sh\necho "$*" >> "$STUB/systemctl"\n' > "$T/bin/systemctl"
chmod +x "$T/bin/"*
printf 'hdmi_force_hotplug=1\n[pi3]\nhdmi_group=1\nhdmi_mode=16\n[all]\n' > "$T/config.txt"
export PATH="$T/bin:$PATH" HDMI_RH_CFG="$T/config.txt"

# a fresh player: its own /run and stub state, a display plugged, offering 4 16 31 32
fresh() { export HDMI_RH_RUN="$T/run$1" STUB="$T/stub$1"; mkdir -p "$HDMI_RH_RUN" "$STUB"
          : > "$STUB/plugged"; echo "4 16 31 32" > "$STUB/modes"; : > "$STUB/asserted"; }
watch() { bash "$RH" --watch; }
# the display leaves, one watch tick, it comes back, one watch tick
cycle() { rm -f "$STUB/plugged"; watch >/dev/null; : > "$STUB/plugged"; watch; }
last_asserted() { tail -n1 "$STUB/asserted"; }
ledger() { cat "$HDMI_RH_RUN/hdmi-mode" 2>/dev/null; }

echo "== N1. the boot pass asserts config.txt's mode and writes the ledger"
fresh 1
bash "$RH" 0 --wait 0 >/dev/null
check "asserted CEA 16 HDMI" '[ "$(last_asserted)" = "CEA 16 HDMI" ]'
check "ledger: CEA 16 HDMI hdmi-rehandshake boot" '[ "$(ledger)" = "CEA 16 HDMI hdmi-rehandshake boot" ]'
watch >/dev/null                                                         # seed: device
check "a display that stays: nothing asserted" '[ "$(wc -l < "$STUB/asserted")" = 1 ]'

echo "== N2. HPlayer2's auto-refresh set CEA 31; the screen leaves and returns -> CEA 31"
echo "CEA 31 HDMI hplayer2 auto-refresh 25 fps" > "$HDMI_RH_RUN/hdmi-mode"   # HPlayer2's line, hdmi.record_mode
out=$(cycle)
check "asserted CEA 31 HDMI, not 16" '[ "$(last_asserted)" = "CEA 31 HDMI" ]'
check "says why" 'echo "$out" | grep -q "re-negotiate CEA 31 HDMI, the last one set (hplayer2 auto-refresh 25 fps)"'
check "ledger: CEA 31 HDMI hdmi-rehandshake watch" '[ "$(ledger)" = "CEA 31 HDMI hdmi-rehandshake watch" ]'
check "no player restart" '[ ! -s "$STUB/systemctl" ]'

echo "== N3. the returning display does not offer CEA 31 -> config.txt's CEA 16"
fresh 3; watch >/dev/null
echo "CEA 31 HDMI hplayer2 auto-refresh 25 fps" > "$HDMI_RH_RUN/hdmi-mode"
echo "4 16" > "$STUB/modes"
out=$(cycle)
check "asserted CEA 16 HDMI" '[ "$(last_asserted)" = "CEA 16 HDMI" ]'
check "says the display does not offer 31" 'echo "$out" | grep -q "does not offer CEA 31"'

echo "== N4. no ledger, or a line that is not one -> config.txt's CEA 16"
fresh 4; watch >/dev/null
cycle >/dev/null
check "no ledger: CEA 16" '[ "$(last_asserted)" = "CEA 16 HDMI" ]'
for bad in "CEA x HDMI" "FOO 31 HDMI" "CEA 31" "" "CEA 31 HDMI; reboot"; do
  fresh "4$RANDOM"; watch >/dev/null
  printf '%s\n' "$bad" > "$HDMI_RH_RUN/hdmi-mode"
  cycle >/dev/null
  check "ledger \"$bad\": CEA 16" '[ "$(last_asserted)" = "CEA 16 HDMI" ]'
done

echo "== N5. the suppression window still holds after a ledger re-assert"
fresh 5; watch >/dev/null
echo "CEA 31 HDMI hplayer2" > "$HDMI_RH_RUN/hdmi-mode"
cycle >/dev/null; n=$(wc -l < "$STUB/asserted")
out=$(cycle)
check "second return inside 90 s: not asserted" '[ "$(wc -l < "$STUB/asserted")" = "$n" ] && echo "$out" | grep -q "suppression window"'

echo "== N6. the late pass asserts config.txt's mode, records it, restarts the player"
fresh 6; echo nodevice > "$HDMI_RH_RUN/hdmi-rehandshake.state"
echo "CEA 31 HDMI hplayer2" > "$HDMI_RH_RUN/hdmi-mode"
bash "$RH" --late >/dev/null
check "asserted CEA 16 HDMI" '[ "$(last_asserted)" = "CEA 16 HDMI" ]'
check "ledger: CEA 16 HDMI hdmi-rehandshake late" '[ "$(ledger)" = "CEA 16 HDMI hdmi-rehandshake late" ]'
check "player try-restarted" 'grep -q "try-restart hplayer2@\*.service" "$STUB/systemctl"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
