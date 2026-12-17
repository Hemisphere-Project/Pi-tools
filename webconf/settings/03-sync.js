const { getLine, replaceLine, exec, bootPath } = require('../utils');
const { confSetsRole, readConf, HPLAYER2_CONF } = require('../netapply');
const fs = require('fs');
const path = require('path');

var syncIface;

const wifiDir = bootPath('wifi');

// Profile templates for a role switch: the card's own wifi/_disabled/ copy
// first, else this checkout's network-tools/profiles (_disabled/ holds the sync
// roles, the top level eth0-dhcp). An installer-made card has no _disabled/ on
// its boot partition (network-tools/README.md), and since RastaOS-7.5 setnet
// makes the NM store exactly /boot/wifi: a copy that silently failed after the
// rm below used to leave no eth0 profile at all, and the card lost its way in
// at the next boot.
const repoProfiles = path.join(__dirname, '..', '..', 'network-tools', 'profiles');
function template(role) {
    const name = role + '.nmconnection';
    for (const p of [path.join(wifiDir, '_disabled', name),
                     path.join(repoProfiles, '_disabled', name),
                     path.join(repoProfiles, name)]) {
        if (fs.existsSync(p)) return p;
    }
    return null;
}

// The /boot/wifi profiles a (sync interface, sync mode) pair needs; null when
// the interface is unknown (the panel sent no SYNC interface).
function rolesFor(iface, mode) {
    if (iface === 0) return [mode === 1 ? 'eth0-sync-STA' : mode === 2 ? 'eth0-sync-AP' : 'eth0-dhcp'];
    if (iface === 1) {
        const roles = mode === 1 ? ['wlan0-sync-STA'] : mode === 2 ? ['wlan0-sync-AP'] : [];
        return roles.concat(['eth0-dhcp']);
    }
    return null;
}
// True when /boot/wifi already carries exactly the sync markers `roles` asks for, and every
// profile of `roles`.
const markerNames = ['eth0-sync-AP', 'eth0-sync-STA', 'wlan0-sync-AP', 'wlan0-sync-STA'];
function sameRole(roles) {
    const has = (r) => fs.existsSync(path.join(wifiDir, r + '.nmconnection'));
    return roles.every(has)
        && markerNames.every(m => has(m) === roles.includes(m));
}
const wlan0Files = [
    path.join(wifiDir, 'wlan0-sync-AP.nmconnection'),
    path.join(wifiDir, 'wlan0-sync-STA.nmconnection'),
    path.join(wifiDir, '_disabled', 'wlan0-sync-AP.nmconnection'),
    path.join(wifiDir, '_disabled', 'wlan0-sync-STA.nmconnection')
];

const settings = {
    'title': 'SYNC',
    'elements': {}
};

settings.elements['synciface'] = {
    label: 'SYNC interface',
    field: 'select|eth0[0],wlan0[1]',
    legend: 'eth0: wired / wlan0: wifi usb dongle',
    value: () => { return fs.existsSync(path.join(wifiDir, 'eth0-sync-STA.nmconnection')) || fs.existsSync(path.join(wifiDir, 'eth0-sync-AP.nmconnection')) ? 0 : 1; },
    apply: (value) => syncIface = parseInt(value)
};

settings.elements['syncmode'] = {
    label: 'SYNC mode',
    field: 'select|disable[0],slave[1],master[2]',
    // Read at every page load: HPlayer2's conf may decide the role instead of this panel.
    legend: () => confSetsRole(readConf())
        ? `${HPLAYER2_CONF} sets this player's sync role: this panel changes its network profiles only`
        : 'a change applies at Save: the network switches, then the player restarts on its new role',
    value: () => {
        if (fs.existsSync(path.join(wifiDir, 'wlan0-sync-AP.nmconnection')) || fs.existsSync(path.join(wifiDir, 'eth0-sync-AP.nmconnection'))) {
            return 2;
        } else if (fs.existsSync(path.join(wifiDir, 'wlan0-sync-STA.nmconnection')) || fs.existsSync(path.join(wifiDir, 'eth0-sync-STA.nmconnection'))) {
            return 1;
        } else {
            return 0;
        }
    },
    apply: (mode) => {
        mode = parseInt(mode);
        const roles = rolesFor(syncIface, mode);
        if (!roles) {
            console.error('[sync] no SYNC interface given — /boot/wifi left as it is');
            return;
        }
        // The page sends every field at every Save. A Save that asks for the role the card
        // already has (same sync markers, every profile the role needs there) touches nothing:
        // re-stamping it from the templates reverted any tuned profile and made setnet and NM
        // re-apply it, on a Save that changed nothing.
        if (sameRole(roles)) return;
        // Resolve every template BEFORE removing anything: a missing one leaves
        // the card's profiles untouched instead of leaving it with none.
        const sources = roles.map(template);
        const missing = roles.filter((r, i) => !sources[i]);
        if (missing.length) {
            console.error(`[sync] no template for ${missing.join(', ')} — /boot/wifi left as it is`);
            return;
        }
        exec(`rm -f ${wifiDir}/wlan0-* ${wifiDir}/eth0-*`);
        roles.forEach((r, i) => exec(`cp "${sources[i]}" "${path.join(wifiDir, r + '.nmconnection')}"`));
    }
};

// The sync channel is the alias that ends the sync SSID, `ssid=synclink-<channel>`. A card with no
// wlan0 sync profile at all (an eth0 role on an installer-made card: no wifi/_disabled/ either)
// has no SSID to read it from: the field came up empty, and the next Save that switched to a
// wlan0 role wrote that empty value over the template's — `ssid=synclink-`. Empty reads and saves
// as 1, the templates' channel; an empty channel is never written.
const DEFAULT_CHANNEL = '1';
// What may follow `synclink-` (32-byte SSID): it is read back as the text after the last '-',
// and a '#' would start a comment.
const CHANNEL_RE = /^[A-Za-z0-9_]{1,23}$/;
function channelOf(file) {
    const l = getLine('ssid=', file);
    const ssid = l ? l.split('=')[1].split('#')[0].trim() : '';
    return ssid.split('-').pop();
}

settings.elements['syncchannel'] = {
    label: 'SYNC channel',
    field: 'text|3',
    legend: 'channel alias for Wifi Sync (allows distinct sync network, wifi only; empty = 1)<br /><br />',
    value: () => {
        const file = wlan0Files.find(f => fs.existsSync(f));
        return (file && channelOf(file)) || DEFAULT_CHANNEL;
    },
    apply: (channel) => {
        const c = String(channel === undefined || channel === null ? '' : channel).trim() || DEFAULT_CHANNEL;
        if (!CHANNEL_RE.test(c)) {
            console.error(`[sync] channel ${JSON.stringify(String(channel))} is not a channel (letters, digits, _) — /boot/wifi left as it is`);
            return;
        }
        for (const file of wlan0Files) {
            // a profile already on that channel is left alone: a plain Save writes nothing
            if (fs.existsSync(file) && channelOf(file) !== c) {
                replaceLine('ssid=', 'ssid=synclink-' + c, file);
            }
        }
    }
};

module.exports = settings;
