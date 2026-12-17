# webconf

Configure pi from web interface

## What a Save does

The page sends every field at every Save; each panel writes its file on the boot partition,
then webconf runs `setnet` (the NM store becomes exactly `/boot/wifi`) and `netapply.js` makes
live only what that Save changed in `/boot/wifi`:

- **a Save that changed nothing runs nothing** — the SYNC panel does not re-stamp the role the card
  already has, and no `nmcli` runs. eth0, the way in, is never taken down: the old
  `nmcli c d eth0` (a connection downed by hand stays blocked from autoconnect until a reboot)
  is gone (pi-tools#t-081).
- **a role switch** is setnet's: the old role's profile leaves the store, NetworkManager drops
  that connection and autoconnects the new one.
- **a profile changed in place** that is the active connection is re-activated
  (`nmcli --wait 0 connection up id …`); an AP profile is setnet's (hostapd), never nmcli's.
- **a SYNC role change** (a `<eth0|wlan0>-sync-<AP|STA>` marker added, removed or changed — the
  files HPlayer2 reads its role from, at start only) restarts the running player
  (`systemctl --no-block try-restart 'hplayer2@*.service'`) after the network commands, so the
  role takes effect without a reboot. Not when `/boot/hplayer2.conf` sets `[sync] role`: HPlayer2
  then ignores the markers, and the SYNC panel's legend says the conf decides.
- **Save & Reboot** runs none of this — the boot applies it all.

Desk proof: `bench/webconf-desk.sh`.
