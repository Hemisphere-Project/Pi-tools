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
