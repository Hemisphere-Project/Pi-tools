# lib-station.sh — station's per-card functions, factored out for sdhub (one terminal, every reader
# a numbered slot). Sourced by sdhub; NOT by station: station keeps running exactly as it was.
# shellcheck shell=bash
#
# Cut from ~/postop/kit/station on 2026-12-17, re-synced with it 2026-12-18 (#t-087's rollback
# rule) and 2026-12-22 (#t-090's fixed number, /boot/id; sha256 below). sdhub warns at start when station changed since the cut, so a fix made in station
# is not silently missing here.
#
# What differs from station, and only this:
#   · every device access goes through hw_* (the real ones below; `sdhub --sim` swaps in fakes)
#   · work/mount dirs are per slot ($RUN/work-$ID, $RUN/mnt-$ID), not per reader serial
#   · the number question goes out as soon as the card's name is known (number_early, during the
#     capture) and is collected after it (settle_number) — the capture runs while it waits
#   · numbers.txt check + append happen under a lock (two slots filing at once)
#   · « local commits never pushed » keeps only what no laptop clone's remotes reach (CLONE_ROOTS,
#     pi-tools#t-088: the card's own remote refs are stale — 17/12 listed 328 commits, all pushed)
#   · a card mounted outside the desktop's automount places is refused, never unmounted
#   · burn: progress from the kernel's per-disk counters + burn-batch's phase lines
#   · write_guard runs before every raw write
#   · HOLD also a card whose /etc/rastaos-release is the image's, whatever its name (pi-tools#t-086:
#     on 17/12 a card already burned and named — 066, 073 — went back in with autoburn on and was
#     burned again; station's rule only saw a fresh 7.5 card still called player-000)
#
# The caller provides: KIT DAY RUN INVOKER IMG BURN CAP KEEP (ROLLBACK_SET ROLLBACK_HEADS, may be empty) STORE MEDIA_RE CONF LEDGER LEDGER_HEAD
#   SLOT ID TAB SERIAL T0 READ_S, and the functions set_state, ask_post, ask_wait, dev_now,
#   card_still_in.
LIB_STATION_CUT=2a78fae081a8360d9d6f3cbb5d2273a89f096e549eb3e3bf422c2e2fdfaabb4f
MAX_SECTORS=$(( 256 * 1024 * 1024 * 2 ))      # 256 GiB in 512-B sectors: anything bigger is not a card

# ── hardware access (real) ───────────────────────────────────────────────────────────────────
hw_blocklist() { ls /sys/block 2>/dev/null; }
hw_sys()       { cat "/sys/block/$1/$2" 2>/dev/null; }          # hw_sys sda size | hw_sys sda sda1/size
hw_udev()      { udevadm info --query=property --name="/dev/$1" 2>/dev/null; }
hw_devid()     { readlink "/sys/block/$1" 2>/dev/null; }          # changes when the reader re-enumerates
hw_dev()       { echo "/dev/$1"; }
hw_isblk()     { [ -b "$1" ]; }
hw_mount()     { mount "$@"; }
hw_umount()    { umount "$@"; }
hw_blockdev()  { blockdev "$@"; }
hw_settle()    { udevadm settle 2>/dev/null; }
hw_rawread()   { dd if="$1" bs=4M status=none; }
hw_image()     { dd if="$1" of="$2" bs=4M conv=noerror,sync status=none; }
hw_kernel()    { journalctl -k --since "$1" --no-pager 2>/dev/null; }
hw_mounts()    { cat /proc/mounts 2>/dev/null; }
hw_sysdisks()  {   # the disks holding this machine's own filesystems: never a slot, never a target
    local m s
    for m in / /home /boot /boot/efi "$DAY" "$KIT" "$(dirname "$IMG")"; do
        s=$(findmnt -no SOURCE -T "$m" 2>/dev/null) || continue
        s=${s%%\[*}
        [ -b "$s" ] && lsblk -nslo NAME,TYPE "$s" 2>/dev/null | awk '$2=="disk"{print $1}'
    done | sort -u
}

# ── the image's release receipt (a file, not a device: the same code runs under --sim) ────────
image_receipt() {   # image_receipt <image file>: /etc/rastaos-release on its p2, read in place — no mount, no root
    local s
    s=$(partx -g -o START -n 2 "$1" 2>/dev/null | tr -d ' ')
    [[ $s =~ ^[0-9]+$ ]] || return 1
    debugfs -R 'cat /etc/rastaos-release' "$1?offset=$(( s * 512 ))" 2>/dev/null
}
img_receipt() {     # img_receipt <image file>: the same, read once per image file (path, size, mtime) for every slot
    local c=$RUN/img-receipt tag
    tag="$1 $(stat -c '%s %Y' "$1" 2>/dev/null)"
    if [ "$(head -1 "$c" 2>/dev/null)" != "$tag" ]; then
        { echo "$tag"; image_receipt "$1"; } > "$c.$$" && mv -f "$c.$$" "$c"
    fi
    tail -n +2 "$c" 2>/dev/null
}

# ── a disk's identity ─────────────────────────────────────────────────────────────────────────
udev_prop() { hw_udev "$1" | sed -n "s/^$2=//p" | head -1; }
serial_of() { local s; s=$(udev_prop "$1" ID_SERIAL_SHORT); [ -z "$s" ] && s=$(udev_prop "$1" ID_SERIAL); echo "$s"; }  # station's + burn-batch's reader id
size_of()   { local s; s=$(hw_sys "$1" size); echo "${s:-0}"; }
statf()     { hw_sys "$1" stat | awk -v f="$2" '{print $f+0}'; }   # /sys/block/<d>/stat: 3 = sectors read, 7 = written
part_name() { if [[ $1 =~ [0-9]$ ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }
mounts_of() {   # mounts_of <disk> -> "<node> <mountpoint>" for the disk and each of its partitions
    hw_mounts | awk -v d="$(hw_dev "$1")" 'index($1, d) == 1 && substr($1, length(d) + 1) ~ /^(p?[0-9]+)?$/ {print $1, $2}' \
        | sed 's/\\040/ /g'
}
free_automounts() {   # unmount the desktop's automounts (and our own); 1 + MOUNTED_ELSEWHERE if mounted anywhere else
    local node mp left=""
    while read -r node mp; do
        [ -n "$mp" ] || continue
        case "$mp" in
            /media/*|/run/media/*|"$RUN"/mnt-*) hw_umount "$mp" 2>/dev/null || left+="$mp " ;;
            *) left+="$mp " ;;
        esac
    done < <(mounts_of "$1")
    MOUNTED_ELSEWHERE=${left% }
    [ -z "$left" ]
}

reader_ok() {   # reader_ok <disk>: a removable USB reader slot or an SD slot, not this machine's disk
    local d=$1
    GUARD_WHY=""
    case "$d" in
        sd[a-z]|sd[a-z][a-z])
            [ "$(hw_sys "$d" removable)" = 1 ] || { GUARD_WHY="$d is not removable"; return 1; }
            [ "$(udev_prop "$d" ID_BUS)" = usb ] || { GUARD_WHY="$d is not on USB"; return 1; } ;;
        mmcblk[0-9]|mmcblk[0-9][0-9]) ;;
        *) GUARD_WHY="$d is not a card reader disk"; return 1 ;;
    esac
    if hw_sysdisks | grep -qx "$d"; then GUARD_WHY="$d holds this machine's own filesystems"; return 1; fi
    return 0
}

write_guard() {   # write_guard <disk>: the last check before a raw write. 1 + GUARD_WHY = refuse
    local d=$1 sz twins
    reader_ok "$d" || return 1
    sz=$(size_of "$d")
    [ "$sz" -gt 0 ] || { GUARD_WHY="no medium in $d"; return 1; }
    [ "$sz" -le "$MAX_SECTORS" ] || { GUARD_WHY="$d is $(( sz / 2097152 )) GB > 256 GB: not a card"; return 1; }
    free_automounts "$d" || { GUARD_WHY="$d is mounted at $MOUNTED_ELSEWHERE"; return 1; }
    [ -n "$SERIAL" ] || { GUARD_WHY="the reader has no serial: burn-batch cannot target it"; return 1; }
    twins=$(serial_twins "$d")
    [ -z "$twins" ] || { GUARD_WHY="reader serial $SERIAL also answers on $twins"; return 1; }
    return 0
}
serial_twins() {  # other disks holding a card whose reader answers to this slot's serial (burn-batch refuses those)
    local x out=""
    for x in $(hw_blocklist); do
        [ "$x" = "$1" ] && continue
        case "$x" in sd*|mmcblk*) ;; *) continue ;; esac
        [ "$(size_of "$x")" -gt 0 ] || continue
        [ "$(serial_of "$x")" = "$SERIAL" ] && out+="$x "
    done
    echo "${out% }"
}

is_keep() {  # is_keep <name>... : one of them is on the §B KEEP list
    local k n
    for n in "$@"; do for k in $KEEP; do [ -n "$n" ] && [ "${n,,}" = "${k,,}" ] && return 0; done; done
    return 1
}
rollback_suspect() {  # rollback_suspect <hplayer2-head> <name>... : 0 = hold it for the rollback signature
    # The 28/09 install kept each player's originals in /data/pt-backup-2026-09-28. Missing on one of
    # ITS players (ROLLBACK_SET, matched like KEEP) whose rootfs still carries a head that install left
    # (ROLLBACK_HEADS) = /data went back to before 28/09. A card off the set never had the backup, and a
    # head outside the list says the card never got the install (replaced before it): no hold, and the
    # second case says so in RB_NOTE. #t-087: on 17/12 the role-only rule held LUCIA_1/2, kouagou3-04
    # and a first Kouagou01-64 on HPlayer2 f32aad3 — none a rollback. An unreadable head still holds.
    local hp=$1 h n k on=""; shift
    RB_NOTE=""
    for n in "$@"; do for k in ${ROLLBACK_SET:-}; do [ -n "$n" ] && [ "${n,,}" = "${k,,}" ] && on=y; done; done
    [ -n "$on" ] || return 1
    [ -n "$hp" ] && [ "$hp" != "?" ] || return 0
    for h in ${ROLLBACK_HEADS:-}; do [[ ${hp,,} == "${h,,}"* ]] && return 0; done
    RB_NOTE="(no pt-backup-2026-09-28, but HPlayer2 $hp is no head the 28/09 install left: not on it, not a hold) "
    return 1
}

# ── the card's number (Thomas 17/12: every card is marked with one — keep it) ─────────────────
guess_number() {   # guess_number <name> -> digits; exit 0 = sure, 1 = a guess to confirm / none   (station, verbatim)
    local n=$1 g
    # known-numbers.txt: "<name> <number> [source]" — names that do not carry their number (W3, Taupaki02…)
    g=$(awk -v n="${n,,}" 'tolower($1)==n && $2 ~ /^[0-9]+$/ {print $2; exit}' "$KIT/known-numbers.txt" 2>/dev/null)
    [ -n "$g" ] && { echo "$g"; GUESS_SRC=table; return 0; }
    GUESS_SRC=name
    if [[ $n =~ ^[Ss][0-9]+-([0-9]+)-[LlPp]$ ]]; then echo "${BASH_REMATCH[1]}"; return 0; fi   # LEA S06-48-P
    if [[ $n =~ ^player-([0-9]{3})$ ]] && [ "${BASH_REMATCH[1]}" != 000 ]; then echo "${BASH_REMATCH[1]}"; return 0; fi
    if [[ $n =~ -([0-9]+)([Pp][Ii])?$ ]]; then                                                # kouagou02-57, LCD6-KARIKIS-35PI
        g=${BASH_REMATCH[1]}; echo "$g"
        [[ $g == 0* ]] && return 1      # -02, -04: a position as often as a number — ask
        return 0
    fi
    return 1
}
number_early() {   # the name is known: a sure number now, else the question goes out while the capture runs
    local g
    NUM=""; NUM_SRC=""; GUESS=""
    if g=$(guess_number "$LABEL"); then
        NUM=$((10#$g)); NUM_SRC=$(awk -v n="${LABEL,,}" 'tolower($1)==n {print "table"; exit}' "$KIT/known-numbers.txt" 2>/dev/null); NUM_SRC=${NUM_SRC:-name}
    else
        [ -n "$g" ] && GUESS=$((10#$g))
        NUM_SRC=pending
        ask_post number "number written on the card?${GUESS:+ [Enter = $GUESS]} (- = none)" "$GUESS"
    fi
}
number_take() {   # number_take <n> [force]: append to numbers.txt under a lock unless used today; else 1 + who used it
    (
        flock 6
        if [ "${2:-}" != force ] && grep -qx "$1" "$RUN/numbers.txt" 2>/dev/null; then
            who=$(grep -lx "$1" "$RUN"/num-* 2>/dev/null | sed 's|.*/num-||' | tr '\n' ' ')
            echo "${who:-numbers.txt}"; exit 1
        fi
        echo "$1" >> "$RUN/numbers.txt"
    ) 6>"$RUN/numbers.lock"
}
settle_number() {  # after the capture: the number final (asked when not sure) -> numbers.txt, NEWNAME
    local a used
    if [ "$NUM_SRC" = pending ]; then
        set_state ASK-NUMBER "read in full — which number is written on the card?"
        while :; do
            ask_wait keep
            a=${REPLY:-$GUESS}
            [ "$a" = - ] && { NUM=""; NUM_SRC=none; break; }
            [[ $a =~ ^[0-9]{1,3}$ ]] && { NUM=$((10#$a)); NUM_SRC=asked; break; }
            ask_post number "number written on the card?${GUESS:+ [Enter = $GUESS]} (- = none) — '$REPLY' is not one" "$GUESS"
        done
    fi
    while [ -n "$NUM" ]; do
        used=$(number_take "$NUM") && break
        used=$(echo $used)
        set_state ASK-NUMBER "number $NUM is already used today by: $used"
        ask_post dupnum "number $NUM already used today by $used — y = keep $NUM anyway, or type the right number" ""
        ask_wait keep
        if [[ $REPLY =~ ^[0-9]{1,3}$ ]]; then NUM=$((10#$REPLY)); NUM_SRC=asked; continue; fi
        number_take "$NUM" force >/dev/null; break          # station: anything but a number keeps it
    done
    if [ -n "$NUM" ]; then NEWNAME=player-$(printf %03d "$NUM"); else NEWNAME=player-000; fi
    set_state FILING "→ $NEWNAME"
}

stamp_name() {   # after the verified burn: hostrename@player-000 -> hostrename@$NEWNAME on p1, its number in /boot/id   (station + hw_*)
    local d D P mp=$RUN/mnt-$ID/boot
    [ "$NEWNAME" = player-000 ] && { NAME_RES=generic; return 0; }
    hw_settle; sleep 1
    d=$(dev_now) || { NAME_RES=card-gone; return 1; }
    D=$(hw_dev "$d"); P=$D; [[ $d =~ [0-9]$ ]] && P=${D}p
    hw_blockdev --rereadpt "$D" 2>/dev/null; hw_settle
    mkdir -p "$mp"
    hw_mount -t vfat "${P}1" "$mp" || { NAME_RES=mount-failed; return 1; }
    if grep -q '^hostrename@player-000' "$mp/starter.txt"; then
        sed -i "s/^hostrename@player-000/hostrename@$NEWNAME/" "$mp/starter.txt"
    fi
    if grep -q "^hostrename@$NEWNAME" "$mp/starter.txt"; then
        NAME_RES=$NEWNAME
        # the card's fixed number, apart from the name it can be given later (pi-tools#t-090)
        echo "${NEWNAME#player-}" > "$mp/id"; sync
        [ "$(cat "$mp/id" 2>/dev/null)" = "${NEWNAME#player-}" ] || NAME_RES=ID-NOT-SET
    else NAME_RES=NAME-NOT-SET; fi
    sync; hw_umount "$mp"
    [ "$NAME_RES" = "$NEWNAME" ]
}

# ── « local commits never pushed », asked of the laptop's own clones (pi-tools#t-088) ─────────
# A card checkout's remote-tracking refs are as old as its last fetch: a patch pushed from the bench
# and never fetched on the card reads as local there. On 17/12 that wrote 118 files naming 131 HPlayer2
# and 197 Pi-tools commits, every one already upstream. The candidates stay the card's own
# `HEAD --branches --not --remotes`; one that a laptop clone of the same repo reaches from ITS remotes
# is pushed. CLONE_ROOTS (postop.conf) = where those clones live; no clone found = the old answer,
# said to be unchecked. Read-only on the clones: no fetch, no lock.
gitq() { git -c safe.directory='*' -C "$@"; }
laptop_clones() {   # laptop_clones <name>...: clones under CLONE_ROOTS whose folder or origin repo is one of the names
    local root g d b u n
    for root in ${CLONE_ROOTS:-}; do
        [ -d "$root" ] || continue
        find "$root" -maxdepth 4 -name .git -prune -print 2>/dev/null | while IFS= read -r g; do
            d=${g%/.git}; b=${d##*/}
            u=$(gitq "$d" --no-optional-locks remote get-url origin 2>/dev/null); u=${u%/}; u=${u%.git}; u=${u##*[/:]}
            for n in "$@"; do
                [ -n "$n" ] && { [ "${b,,}" = "${n,,}" ] || [ "${u,,}" = "${n,,}" ]; } && { echo "$d"; break; }
            done
        done
    done | sort -u
}
unpushed() {   # unpushed <card checkout>: sets UP_L (card-local commits) UP_MISS (those no laptop clone's
    # remotes reach, newest first, one sha a line) UP_N (their count) UP_CLONES (the clones asked; empty = unchecked)
    local rd=$1 n u cand c
    n=${rd##*/}
    u=$(gitq "$rd" --no-optional-locks remote get-url origin 2>/dev/null); u=${u%/}; u=${u%.git}; u=${u##*[/:]}
    cand=$(gitq "$rd" --no-optional-locks rev-list HEAD --branches --not --remotes 2>/dev/null)
    UP_L=$(grep -c . <<<"$cand"); UP_MISS=""; UP_N=0; UP_CLONES=""
    [ "$UP_L" -gt 0 ] || return 0
    UP_MISS=$cand
    UP_CLONES=$(laptop_clones "$n" "$u")
    if [ -n "$UP_CLONES" ]; then
        UP_MISS=$(LC_ALL=C comm -23 <(LC_ALL=C sort -u <<<"$cand") \
                      <(while IFS= read -r c; do gitq "$c" --no-optional-locks rev-list --remotes 2>/dev/null; done <<<"$UP_CLONES" | LC_ALL=C sort -u))
        [ -n "$UP_MISS" ] && UP_MISS=$(grep -Fx -f <(printf '%s\n' "$UP_MISS") <<<"$cand")   # back in the card's order
    fi
    UP_N=$(grep -c . <<<"$UP_MISS")
}

# ── §A, extended (station's read_card) ───────────────────────────────────────────────────────
read_card() {   # read_card <disk> — sets LABEL O VERDICT REASON + ledger fields; 2 = refused (mounted elsewhere), 3 = card left
    local d=$1 D P M=$RUN/mnt-$ID W=$RUN/work-$ID p mp g rd n b=n r=n dd=n
    D=$(hw_dev "$d"); P=$D; [[ $d =~ [0-9]$ ]] && P=${D}p
    local kstart; kstart=$(date '+%Y-%m-%d %H:%M:%S')
    rm -rf "$W"; mkdir -p "$W" "$M"/{boot,root,data}
    FILED=0
    free_automounts "$d" || { VERDICT=REFUSED; REASON="mounted at $MOUNTED_ELSEWHERE — not touching it"; return 2; }
    hw_blockdev --setro "$D"; for p in "$P"[0-9]*; do hw_isblk "$p" && hw_blockdev --setro "$p"; done
    { date -Is; echo "reader $SERIAL (slot $SLOT, $TAB) on $D"; lsblk -b -o NAME,SIZE,FSTYPE,LABEL,UUID,PARTUUID "$D"; sfdisk -d "$D"; } > "$W/card.txt" 2>&1

    # fsck BEFORE any mount: e2fsck -n refuses a mounted filesystem
    set_state CAPTURE "fsck, read-only"
    for p in 2 3; do
        hw_isblk "${P}$p" || continue
        dumpe2fs -h "${P}$p" > "$W/sb-p$p.txt" 2>&1
        e2fsck -fn "${P}$p" > "$W/fsck-p$p.txt" 2>&1; echo "e2fsck-exit=$?" >> "$W/fsck-p$p.txt"
    done
    hw_isblk "${P}1" && hw_mount -o ro "${P}1" "$M/boot" && b=y
    hw_isblk "${P}2" && hw_mount -t ext4 -o ro,noload "${P}2" "$M/root" && r=y
    hw_isblk "${P}3" && hw_mount -t ext4 -o ro,noload "${P}3" "$M/data" && dd=y

    HOST=$(head -1 "$M/root/etc/hostname" 2>/dev/null | tr -cd 'A-Za-z0-9._-')
    SN=$(sed -n 's/^[[:space:]]*hostrename@\([^[:space:]#]*\).*/\1/p' "$M/boot/starter.txt" 2>/dev/null | head -1 | tr -cd 'A-Za-z0-9._-')
    VER=$(head -1 "$M/boot/VERSION" 2>/dev/null | awk '{print $1}' | tr -cd 'A-Za-z0-9._-')
    ROLE=$(ls "$M/boot/wifi" 2>/dev/null | grep -- '-sync-' | sed 's/\.nmconnection$//' | tr '\n' ' ' | sed 's/ $//')
    REL=$(cat "$M/root/etc/rastaos-release" 2>/dev/null)
    LABEL=${SN:-${HOST:-card-$(date +%H%M%S)}}
    number_early                                   # sdhub: identified — the number question goes out now
    set_state CAPTURE "boot partition"

    if [ $b = y ]; then
        hw_rawread "${P}1" 2>>"$W/errors.txt" | zstd -q -1 -T2 -o "$W/p1-boot.img.zst" 2>>"$W/errors.txt"
        mkdir -p "$W/boot"
        (cd "$M/boot" && cp -a --parents config.txt cmdline.txt starter.txt VERSION pitools.txt hplayer2.conf wifi "$W/boot/" 2>/dev/null)
        (cd "$M/boot" && find . -maxdepth 1 -type f \( -name '*.txt' -o -name '*.conf' -o -name '*.cfg' -o -name '*.json' -o -name '*.sh' \) \
            ! -name 'LICENCE*' -exec cp -a {} "$W/boot/" \; 2>/dev/null)
    fi

    # /data: everything but media, then media once per distinct file
    MEDIA_N=0; MEDIA_NEW=0; MEDIA_ERR=0; MEDIA_SET=none
    if [ $dd = y ]; then
        set_state CAPTURE "/data without media"
        # everything but media/ and lost+found/; a file over 100 MB elsewhere is listed, not copied
        (cd "$M/data" && find . -regextype posix-extended -xdev \( -path ./media -o -path './media.*' -o -path ./lost+found \) -prune -o -type f -size +100M ! -iregex "$MEDIA_RE" -printf '%s %p\n' 2>/dev/null) > "$W/data-bigfiles.txt"
        [ -s "$W/data-bigfiles.txt" ] || rm -f "$W/data-bigfiles.txt"
        (cd "$M/data" && find . -regextype posix-extended -xdev \( -path ./media -o -path './media.*' -o -path ./lost+found \) -prune -o \( -type f -size -100M ! -iregex "$MEDIA_RE" -o -type l \) -print0 2>/dev/null \
            | tar --null -T - -czf "$W/data-nomedia.tgz" 2>>"$W/errors.txt")
        # media is NOT copied (Thomas 17/12: the artists asked for it to be deleted): names and sizes only
        (cd "$M/data" && find . -regextype posix-extended -xdev -type f \( -path './media/*' -o -path './media.*/*' -o -iregex "$MEDIA_RE" \) \
            -printf '%s\t%TY-%Tm-%Td\t%p\n' 2>/dev/null | sort -t$'\t' -k3) > "$W/media-list.txt"
        MEDIA_N=$(grep -c '\./media/' "$W/media-list.txt")
        [ -s "$W/media-list.txt" ] && MEDIA_SET=$(cut -f1,3 "$W/media-list.txt" | md5sum | cut -c1-8)
    fi

    # rootfs: the checklist's manifest (comparable with the packs' tree files) + what to keep
    UNPUSHED=""; UP_LOCAL=0
    if [ $r = y ]; then
        set_state CAPTURE "rootfs manifest"
        (cd "$M/root" && find opt/Pi-tools etc usr/local -path '*/.git' -prune -o -type f -print0 2>/dev/null | sort -z | xargs -0 md5sum) > "$W/root.md5" 2>/dev/null
        # the whole rootfs, bit for bit (read later with debugfs, no root needed): whatever was customised is in it
        set_state CAPTURE "rootfs image"
        hw_rawread "${P}2" 2>>"$W/errors.txt" | zstd -q -1 -T2 -o "$W/p2-rootfs.img.zst" 2>>"$W/errors.txt"
        # every file's size/mtime/mode: the quick diff against the base image
        set_state CAPTURE "rootfs stat + git"
        (cd "$M/root" && find . -regextype posix-extended -xdev -printf '%y %m %s %TY-%Tm-%Td_%TH:%TM %p\n' 2>/dev/null | sort -k5) > "$W/root-stat.txt"
        # rootfs media is the artists' too: list it, the image above is the only copy (purge on request)
        (cd "$M/root" && find . -regextype posix-extended -xdev -type f -iregex "$MEDIA_RE" -size +1M -printf '%s\t%p\n' 2>/dev/null) > "$W/root-media-list.txt"
        [ -s "$W/root-media-list.txt" ] || rm -f "$W/root-media-list.txt"
        for g in "$M"/root/opt/*/.git "$M"/data/*/.git; do
            [ -e "$g" ] || continue
            rd=${g%/.git}; n=$(basename "$rd")
            { git -c safe.directory='*' -C "$rd" --no-optional-locks log -1 --format='%H %cs %s'
              git -c safe.directory='*' -C "$rd" --no-optional-locks rev-parse --abbrev-ref HEAD
              git -c safe.directory='*' -C "$rd" --no-optional-locks status --porcelain
              git -c safe.directory='*' -C "$rd" --no-optional-locks stash list
              git -c safe.directory='*' -C "$rd" --no-optional-locks log --oneline -8; } > "$W/git-$n.txt" 2>&1
            git -c safe.directory='*' -C "$rd" --no-optional-locks diff HEAD > "$W/git-$n.diff" 2>/dev/null
            unpushed "$rd"
            UP_LOCAL=$(( UP_LOCAL + UP_L ))
            [ "$UP_L" -gt 0 ] && echo "card-local commits: $UP_L · on no laptop clone's remotes: $UP_N · asked: $([ -n "$UP_CLONES" ] && tr '\n' ' ' <<<"$UP_CLONES" || echo 'no laptop clone under CLONE_ROOTS — unchecked')" >> "$W/git-$n.txt"
            if [ "$UP_N" -gt 0 ]; then
                gitq "$rd" --no-optional-locks log --oneline --no-walk=unsorted --stdin <<<"$UP_MISS" > "$W/git-$n.local-commits.txt" 2>/dev/null
                up_k=1
                while IFS= read -r up_s; do   # oldest first, numbered as one series
                    gitq "$rd" --no-optional-locks format-patch -q --root -1 --start-number $up_k -o "$W/patches-$n" "$up_s" 2>/dev/null
                    up_k=$(( up_k + 1 ))
                done < <(tac <<<"$UP_MISS")
                UNPUSHED+="$n $UP_N$([ -n "$UP_CLONES" ] && echo " of $UP_L" || echo " (unchecked: no laptop clone)") · "
            fi
            [ -s "$W/git-$n.diff" ] || rm -f "$W/git-$n.diff"
        done
        # the checklist's file name, kept for its readers
        [ -f "$W/git-HPlayer2.txt" ] && { head -1 "$W/git-HPlayer2.txt"; sed -n '3,$p' "$W/git-HPlayer2.txt" | grep -E '^( M|M |\?\?| D|A |MM)' ; } > "$W/hplayer2.txt"
    fi
    UNPUSHED=${UNPUSHED% · }
    [ -n "$UNPUSHED" ] || UNPUSHED="none$([ "$UP_LOCAL" -gt 0 ] && echo " — the card's $UP_LOCAL local commit(s) are all on a laptop clone's remotes")"

    # kernel complaints about this device during the read
    hw_kernel "$kstart" | grep -E "(dev |\[|\b)${d}(p?[0-9]+)?\b" | grep -i -E "error|fail|offline|critical|reset" > "$W/kernel.txt"
    IOERR=$(grep -c -i 'I/O error' "$W/kernel.txt")

    # ── the summary (the checklist's lines + the extras) ──
    HP=$(head -1 "$W/hplayer2.txt" 2>/dev/null | cut -c1-12)
    HPE=$(tail -n +2 "$W/hplayer2.txt" 2>/dev/null | grep -c .)
    PTB=$([ -d "$M/data/pt-backup-2026-09-28" ] && echo present || { [ $dd = y ] && echo ABSENT || echo '?'; })
    DIAG=$(cat "$M/data/var/diag-armed" 2>/dev/null || echo absent)
    TRAIL=$(ls "$M/data/var/log/journal-export" 2>/dev/null | sed -n '$p')
    # the receipt, the WHOLE file: a burn is a byte copy, so a card burned from this image carries the
    # image's receipt to the second (UPDATED_AT); one updated in place to the same tag does not
    REL_TAG=$(sed -n 's/^RASTAOS_TAG=//p' <<<"$REL" | head -1)
    REL_IMG=$(img_receipt "$(. "$CONF" 2>/dev/null; echo "$IMG")")   # the image burn_card will write (CONF read live, as there)
    REL_SAME=0; [ -n "$REL" ] && [ "$REL" = "$REL_IMG" ] && REL_SAME=1
    SBD=$W
    sbval() { grep -E "^$2:" "$SBD/sb-p$1.txt" 2>/dev/null | sed 's/^[^:]*:[[:space:]]*//'; }
    fsx()   { sed -n 's/^e2fsck-exit=//p' "$SBD/fsck-p$1.txt" 2>/dev/null; }
    {
        echo "== $LABEL  (reader $TAB …${SERIAL: -6}, $(date '+%H:%M'))  mounted: boot=$b root=$r data=$dd"
        echo "host: $HOST | starter: $(grep -i -E '^[[:space:]]*(hostrename|hplayer2|synczinc)' "$M/boot/starter.txt" 2>/dev/null | tr -s ' \n' ' ') | VERSION: ${VER:-?}"
        echo "role: ${ROLE:-none}  | wifi/: $(ls "$M/boot/wifi" 2>/dev/null | tr '\n' ' ')"
        echo "hdmi: $(grep -E '^[[:space:]]*(hdmi_|config_hdmi_boost|disable_overscan|framebuffer_|dtoverlay=vc4)' "$M/boot/config.txt" 2>/dev/null | tr -d '\r' | tr '\n' ' ')"
        echo "hplayer2: ${HP:-?} local-edits=$HPE | checkouts: $(cd "$W" && ls git-*.txt 2>/dev/null | sed 's/git-//;s/\.txt//' | tr '\n' ' ')| diffs: $(cd "$W" && ls git-*.diff 2>/dev/null | tr '\n' ' ')"
        echo "pt-backup-2026-09-28: $PTB"
        echo "diag-armed: $DIAG | hp-prev-head: $(cat "$M/data/hp-prev-head" 2>/dev/null || echo absent)"
        echo "trail: $(ls "$M/data/var/log/journal-export" 2>/dev/null | sed -n '1p;$p' | tr '\n' ' ')| blackbox.log $(du -h "$M/data/var/log/blackbox.log" 2>/dev/null | cut -f1)"
        for p in 2 3; do echo "fs p$p: $(grep -E '^(Filesystem state|FS Error count|Mount count|Last mount time|Last write time)' "$W/sb-p$p.txt" 2>/dev/null | tr -s ' ' | tr '\n' ' ')$(tail -1 "$W/fsck-p$p.txt" 2>/dev/null)"; done
        echo "media (listed, NOT copied): $MEDIA_N file(s) in /data/media, set $MEDIA_SET$([ -s "$W/root-media-list.txt" ] && echo " · $(wc -l < "$W/root-media-list.txt") media file(s) on the rootfs, see root-media-list.txt")"
        echo "local commits never pushed: $UNPUSHED"
        echo "kernel: $IOERR I/O error line(s) during the read$( [ -s "$W/kernel.txt" ] && echo " — see kernel.txt")"
        echo "release receipt: ${REL_TAG:-$([ -n "$REL" ] && echo 'no tag' || echo none)}$([ "$REL_SAME" = 1 ] && echo " — identical to the image's: burned from it already")"
    } > "$W/summary.txt"

    # ── verdict ──
    VERDICT=OK; REASON=""
    [ "$b$r$dd" = yyy ]                     || { VERDICT=HOLD; REASON+="mount boot=$b root=$r data=$dd; "; }
    [ "$IOERR" -gt 0 ] || [ "$MEDIA_ERR" -gt 0 ] && { VERDICT=HOLD; REASON+="I/O errors ($IOERR kernel, $MEDIA_ERR media) → image it, condemn; "; }
    if [ "$PTB" = ABSENT ]; then
        if rollback_suspect "$HP" "$LABEL" "$HOST" "$SN"; then VERDICT=HOLD; REASON+="28/09 player without pt-backup-2026-09-28 = rollback signature → condemn?; "
        else REASON+=$RB_NOTE; fi
    fi
    [ -n "$ROLE" ] && [ $dd = y ] && [ "$MEDIA_N" = 0 ] && { VERDICT=HOLD; REASON+="sync player with no media; "; }
    if [ "$REL_SAME" = 1 ]; then   # whatever its name: a burned card is renamed on p1 (066, 073 on 17/12)
        VERDICT=HOLD; REASON+="already carries this image (receipt ${REL_TAG:-?} = the image's) — burned before? [k] leaves it as is; "
    else
        case "$VER" in 7.5*) [ -z "$SN" ] || [ "$SN" = player-000 ] && { VERDICT=HOLD; REASON+="already a fresh 7.5 card — done before?; "; } ;; esac
    fi
    is_keep "$LABEL" "$HOST" "$SN"         && { VERDICT=HOLD; REASON+="§B bench player (KEEP list) — boot it on its old card first, or [b] to skip §B; "; }
    for p in 2 3; do [ "$(fsx $p)" = "" ] || [ "$(fsx $p)" -lt 4 ] || REASON+="(p$p e2fsck exit $(fsx $p): errors recorded, not a hold) "; done
    echo "verdict: $VERDICT  ${REASON}" >> "$W/summary.txt"

    hw_umount -q "$M/boot" "$M/root" "$M/data" 2>/dev/null

    # sdhub: a card pulled mid-read makes every read fail fast — never file that as a read
    if declare -F capture_ok >/dev/null && ! capture_ok; then VERDICT=ABORTED; REASON="the card left during the read"; return 3; fi

    settle_number      # after the capture: a card waiting for its number is already read in full

    # file it under its name (mkdir is the cross-tab lock on the name)
    local base=$LABEL i=1
    while ! mkdir "$DAY/cards/$LABEL" 2>/dev/null; do i=$((i+1)); LABEL="$base~$i"; done
    O=$DAY/cards/$LABEL
    mv -T "$W" "$O" 2>/dev/null || { cp -a "$W/." "$O/" && rm -rf "$W"; }
    FILED=1
    sed -i "1s/^== $base /== $LABEL /" "$O/summary.txt"
    chown -R "$INVOKER": "$O" 2>/dev/null
    [ -n "$NUM" ] && echo "$NUM" > "$RUN/num-$LABEL"
    echo "number: ${NUM:-none} ($NUM_SRC) → fresh name $NEWNAME" >> "$O/summary.txt"

    SBD=$O
    L_FIELDS="$HOST,$SN,$VER,${ROLE// /+},${HP:-},$HPE,$PTB,$DIAG,$TRAIL,$(sbval 2 'Filesystem state' | tr ' ,' '_;'),$(fsx 2),$(sbval 3 'Filesystem state' | tr ' ,' '_;'),$(fsx 3),$(sbval 3 'Mount count'),$IOERR,$MEDIA_N,$MEDIA_NEW,$MEDIA_SET"
    return 0
}

ledger() {  # ledger <burn result>   (station's columns; tab = S<slot>)
    local reason=${REASON//,/;}
    (
        flock 7
        [ -s "$LEDGER" ] || echo "$LEDGER_HEAD" > "$LEDGER"
        echo "$(date -Is),$TAB,$SERIAL,$LABEL,${NUM:-},$NEWNAME,$L_FIELDS,$VERDICT,\"${reason%; }\",$1,$READ_S,$(( $(date +%s) - T0 ))" >> "$LEDGER"
    ) 7>"$RUN/ledger.lock"
    chown "$INVOKER": "$LEDGER" 2>/dev/null
    LEDGERED=1
}

image_card() {  # §C: the whole card, bit for bit, read errors padded (station's [i])
    local d D
    d=$(dev_now) || return 1
    D=$(hw_dev "$d")
    PROG="$d:3:$(statf "$d" 3):$(size_of "$d")"
    set_state IMAGING "→ images/$LABEL.img"
    hw_image "$D" "$DAY/images/$LABEL.img" 2>>"$O/errors.txt"
    PROG=""
    chown "$INVOKER": "$DAY/images/$LABEL.img" 2>/dev/null
}

burn_slot() {  # take one of CAP burn tokens (fd 8), across all station tabs and sdhub slots — station's lock files
    local i
    while :; do
        CAP=$(. "$KIT/postop.conf" 2>/dev/null; echo "${CAP:-5}")   # read live: the cap can change mid-run
        for i in $(seq 1 "$CAP"); do
            exec 8>"$RUN/burn-slot-$i.lock"
            flock -n 8 && return 0
            exec 8>&-
        done
        set_state WAIT-BURN "all $CAP burn slots busy"
        card_still_in || return 1
        sleep 3
    done
}

burn_card() {  # → BURN_RES: Pi-tools burn-batch on this slot's reader; burn + verify byte for byte + p4, then the name
    local d D P p rc bbpid phase last="" imgsec
    burn_slot || { BURN_RES=card-gone; return 1; }
    d=$(dev_now) || { BURN_RES=card-gone; exec 8>&-; return 1; }
    . "$CONF"                       # IMG may have moved on since sdhub started (7.5 → 7.5.1)
    write_guard "$d" || { BURN_RES="REFUSED"; REASON+="burn refused: $GUARD_WHY; "; exec 8>&-; return 1; }
    D=$(hw_dev "$d"); P=$D; [[ $d =~ [0-9]$ ]] && P=${D}p
    hw_blockdev --setrw "$D"; for p in "$P"[0-9]*; do hw_isblk "$p" && hw_blockdev --setrw "$p"; done
    imgsec=$(( $(stat -c %s "$IMG") / 512 ))
    set_state BURN "$(basename "$IMG" .img) — starting burn-batch"
    BURNBATCH_LOG=$DAY/burn-batch.csv bash "$BURN" -y --no-fsck --flightbox "$IMG" "$SERIAL" > "$O/burn.txt" 2>&1 &
    bbpid=$!
    while kill -0 "$bbpid" 2>/dev/null; do
        phase=$(grep -o '^== phase [0-9]' "$O/burn.txt" 2>/dev/null | tail -1)
        if [ "$phase" != "$last" ]; then
            last=$phase
            case "$phase" in
                *3) PROG="$d:7:$(statf "$d" 7):$imgsec"; set_state BURN "writing $(basename "$IMG")" ;;
                *4) PROG="$d:3:$(statf "$d" 3):$imgsec"; set_state VERIFY "cmp against the image, byte for byte" ;;
                *5) PROG="";                             set_state P4 "flightbox p4 at the card's tail" ;;
            esac
        fi
        sleep 1
    done
    wait "$bbpid"; rc=$?
    PROG=""
    exec 8>&-
    chown "$INVOKER": "$O/burn.txt" 2>/dev/null
    if [ "$rc" = 0 ]; then
        BURN_RES=verified$(grep -q 'p4 ok' "$O/burn.txt" && echo +p4 || { grep -q REFUSED "$O/burn.txt" && echo -p4refused; })
        set_state STAMP "hostrename@$NEWNAME on p1"
        stamp_name; BURN_RES+=" $NAME_RES"
        return 0
    fi
    BURN_RES=FAILED; return 1
}
