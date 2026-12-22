# hostrename

hostrename [name]

systemctl start hostrename@[name]

Sets the hostname and the `ssid=` of every `*-hotspot.nmconnection` in `/boot/wifi`. The durable name is
the `hostrename@<name>` line in `/boot/starter.txt` (webconf's NAME panel edits it), applied at each boot.

## The fixed number: `/boot/id`

A card can carry a number that renaming never changes: `/boot/id`, one line, three digits (`012`).

- `hostrename` adds `-<id>` to the hostname and the hotspot name, unless the name already ends with it:
  `player-012` stays `player-012`, `Lacroix3` becomes `Lacroix3-012`. A name too long is cut, not the number
  (hostname 63 characters, SSID 32).
- **Who writes it**: the burn station (`bench/postop/`), from the number it names the card with. A card
  without one whose `starter.txt` line is `hostrename@player-NNN` writes it once, at its next boot.
  `player-000`, the image's own name, gives none.
- **No `/boot/id`**: names behave as before. `image/rastaos-bake --only seal` removes it from the image.
- To change it, edit the file. What is not a number from 1 to 999 is ignored, and logged.
- A `{N}` in a `/boot/wifi` profile is the hostname's trailing number (`network-tools/setnet`): on a
  numbered card, that is the fixed number.

## Back to freshly burned: `player-reset`

    player-reset          what would go, what stays; changes nothing
    player-reset 012      do it, then reboot: the number is this card's own, typed as the confirmation

- **Goes**: every media but `0_mire.mp4` (a half-finished USB copy, `/data/media.sync`, too), the saved
  player settings (`/data/hplayer2*.cfg`), the sync profiles in `/boot/wifi` and in NetworkManager's store
  (eth0 gets `eth0-dhcp` back, the sync channel goes back to 1), and the name: `player-<number>`, last.
- **Nothing is written as a playlist**: with no saved settings and no other media, HPlayer2 plays the mire.
- **The mire** comes back from `/usr/local/share/pitools/0_mire.mp4` if it was deleted or replaced. The bake
  puts that copy there; an older image has none.
- **Refused, nothing changed** (exit 2): a number that is not the card's, a card with no number, no mire
  anywhere, a USB stick that would bring a sync profile back at the next boot.
- **Stays**, because the card holds no copy of what it was burned with: the hotspot password, the HDMI
  resolution, the hotspot's off timer. Also `/boot/hplayer2.conf` (the card's role file: a sync role set there
  still holds), `/data/audiohub.conf`, `/data/media.parked*`, the logs, and anything on a USB stick.
- It runs in its own unit, so the player's page can call it: `journalctl -u player-reset`. Cut half way, run
  it again. `--no-reboot` does it in the shell and stops there: the new name then waits for a boot.
