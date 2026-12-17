// netapply — what one webconf Save changed in /boot/wifi, and the least it takes to make that live.
//
// Every Save runs `setnet`, which makes NetworkManager's store exactly /boot/wifi and reloads it
// (RastaOS-7.5). A reload already does most of a role switch: the old role's profile leaves the
// store, NM deactivates it with reason connection-removed (no autoconnect block, NM 1.14
// nm-policy.c connection_removed), and the device autoconnects its best remaining profile.
// What a reload does NOT do, and what this adds:
//
//   - a profile CHANGED IN PLACE (same file, new content) that is the active connection keeps
//     running on its old settings until it is activated again: `nmcli --wait 0 connection up id`
//     (a slave's new sync channel, an edited eth0 profile). Never `down`: a connection taken down
//     by hand stays blocked from autoconnect until a reboot. An AP profile is setnet's (hostapd,
//     restarted by setnet when its config changed) and is never handed to nmcli.
//   - an AP profile REMOVED (a sync master back to solo, or turned slave) takes its address with
//     it: setnet stops hostapd@<iface> and gives the interface back to NM, yet a card left sync on
//     17/12 with wlan0 still holding 10.1.0.1 until the next reboot (pi-tools#t-083) — and a
//     master turned wlan0 slave would answer as the master it now follows. So the address goes
//     here, that one address on that interface (`ip -4 addr flush dev <iface> to <ip>/32`: exit 0
//     and a no-op once hostapd's ExecStopPost took it) — unless a profile still on that interface
//     carries it. It runs first, the moment setnet returns: a new slave's lease comes seconds
//     later (scan for the hidden master, associate, DHCP). It must, on these kernels
//     (promote_secondaries = 0, bench-02 17/12): a lease already there as a SECONDARY in the
//     same /24 would go with the primary it sits behind.
//   - HPlayer2 reads its sync role from the /boot/wifi markers at start only: a Save that added,
//     removed or changed a marker restarts the running player unit — unless /boot/hplayer2.conf
//     [sync] role decides the role, which the markers then do not.
//
// A Save that changed nothing runs nothing: no nmcli, no restart. A Save & Reboot runs nothing
// either — the boot applies it all.

const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const EXT = '.nmconnection';
// The files HPlayer2's markers_sync() reads (core/engine/bootconf.py).
const SYNC_MARKER = /^(eth0|wlan0)-sync-(AP|STA)\.nmconnection$/;
// Where HPlayer2 reads its conf (bootconf: HPLAYER2_CONF, else /boot/hplayer2.conf): a [sync]
// role there wins over the markers.
const HPLAYER2_CONF = process.env.HPLAYER2_CONF || '/boot/hplayer2.conf';
const PLAYER_UNITS = 'hplayer2@*.service';

// name -> content of the top-level profiles of a /boot/wifi folder.
function snapshot(dir) {
    const out = {};
    let names = [];
    try { names = fs.readdirSync(dir); } catch (err) { return out; }
    for (const name of names) {
        if (!name.endsWith(EXT)) continue;
        const p = path.join(dir, name);
        try { if (fs.statSync(p).isFile()) out[name] = fs.readFileSync(p, 'utf8'); } catch (err) { /* gone meanwhile */ }
    }
    return out;
}

function diff(before, after) {
    const added = [], removed = [], changed = [];
    for (const name of Object.keys(after)) {
        if (!(name in before)) added.push(name);
        else if (before[name] !== after[name]) changed.push(name);
    }
    for (const name of Object.keys(before)) if (!(name in after)) removed.push(name);
    return { added: added.sort(), removed: removed.sort(), changed: changed.sort() };
}

// The keyfile fields this needs: id (NM falls back to the file name), type, wifi mode, the
// interface (setnet's profile_iface: interface-name, else the file name before its first '-',
// wlan0-sync-AP -> wlan0) and the static address (ipv4.address1 up to its gateway: 10.1.0.1/24).
function profile(text, name) {
    const d = {};
    let section = '';
    for (let line of (text || '').split('\n')) {
        line = line.trim();
        if (!line || line[0] === '#' || line[0] === ';') continue;
        if (line[0] === '[' && line.endsWith(']')) { section = line.slice(1, -1).trim(); continue; }
        const i = line.indexOf('=');
        if (i > 0) d[section + '.' + line.slice(0, i).trim()] = line.slice(i + 1).trim();
    }
    const base = (name || '').replace(/\.nmconnection$/, '');
    return {
        id: d['connection.id'] || base,
        type: d['connection.type'] || '',
        mode: d['wifi.mode'] || '',
        iface: d['connection.interface-name'] || base.split('-')[0],
        addr: (d['ipv4.address1'] || '').split(',')[0].trim()
    };
}

// `10.1.0.1/24` -> `10.1.0.1`; '' for anything that is not a plain IPv4 address (no address, a
// {N} token only setnet renders): what cannot be read exactly is never flushed.
function ipv4(addr) {
    const ip = String(addr || '').split('/')[0];
    return /^\d{1,3}(\.\d{1,3}){3}$/.test(ip) ? ip : '';
}

// Names out of `nmcli -t -f NAME connection show --active` (terse mode escapes ':' and '\').
function parseActive(out) {
    return new Set(String(out || '').split('\n').filter(Boolean)
        .map(l => l.replace(/\\(.)/g, '$1')));
}

// True when an HPlayer2 conf text sets [sync] role (any value, `none` included): HPlayer2 then
// takes the role from there and ignores the /boot/wifi markers (bootconf.resolve_sync). Read the
// way its ConfigParser reads it: section names as written, keys in any case, `=` or `:`.
function confSetsRole(text) {
    let section = null;
    for (let line of String(text || '').split('\n')) {
        line = line.trim();
        if (!line || line[0] === '#' || line[0] === ';') continue;
        const s = line.match(/^\[(.*)\]$/);
        if (s) { section = s[1]; continue; }
        if (section === 'sync' && /^role\s*[=:]/i.test(line)) return true;
    }
    return false;
}

function readConf(file) {
    try { return fs.readFileSync(file || HPLAYER2_CONF, 'utf8'); } catch (err) { return ''; }
}

// What to run after a Save, from the /boot/wifi snapshots taken before it and after setnet.
//   ctx.reboot    the Save asked for a reboot: run nothing
//   ctx.isActive  id -> true when that connection is active now (asked only for a changed profile)
//   ctx.conf      the text of HPlayer2's conf ('' when absent)
// Returns { cmds: [argv...], notes: [string...] }.
function plan(before, after, ctx) {
    const cmds = [], notes = [];
    if (ctx.reboot) return { cmds, notes };
    const d = diff(before, after);

    // A removed AP profile's address, first: off the interface before NM or the player use it.
    for (const name of d.removed) {
        const was = profile(before[name], name), ip = ipv4(was.addr);
        if (was.type !== 'wifi' || was.mode !== 'ap' || !ip || !/^[\w.-]+$/.test(was.iface)) continue;
        const kept = Object.keys(after).some(n => {
            const p = profile(after[n], n);
            return p.iface === was.iface && ipv4(p.addr) === ip;
        });
        if (kept) continue;
        notes.push(`AP profile ${name} removed: ${ip} leaves ${was.iface}`);
        cmds.push(['ip', '-4', 'addr', 'flush', 'dev', was.iface, 'to', ip + '/32']);
    }

    for (const name of d.changed) {
        const now = profile(after[name], name), was = profile(before[name], name);
        if (now.type === 'wifi' && now.mode === 'ap') continue;     // hostapd's, via setnet
        if (!(ctx.isActive(now.id) || (was.id !== now.id && ctx.isActive(was.id)))) continue;
        cmds.push(['nmcli', '--wait', '0', 'connection', 'up', 'id', now.id]);
    }

    // The player last: it starts on the network the lines above settle (as at boot, where it
    // does not wait for a lease either).
    const markers = d.added.concat(d.removed, d.changed).filter(n => SYNC_MARKER.test(n));
    if (markers.length) {
        if (confSetsRole(ctx.conf)) {
            notes.push(`sync profiles changed (${markers.join(' ')}), but ${HPLAYER2_CONF} [sync] role decides the player's role: player not restarted`);
        } else {
            notes.push(`sync profiles changed (${markers.join(' ')}): restarting the player so it takes the new role`);
            cmds.push(['systemctl', '--no-block', 'try-restart', PLAYER_UNITS]);
        }
    }
    return { cmds, notes };
}

function run(argv) {
    try {
        execFileSync(argv[0], argv.slice(1), { stdio: 'pipe', timeout: 30000 });
        return true;
    } catch (err) {
        console.error(`[netapply] '${argv.join(' ')}' failed:`, err.message);
        return false;
    }
}

function activeConnections() {
    try {
        return parseActive(execFileSync('nmcli', ['-t', '-f', 'NAME', 'connection', 'show', '--active'],
                                        { stdio: 'pipe', timeout: 10000 }).toString());
    } catch (err) {
        console.error('[netapply] nmcli could not list the active connections:', err.message);
        return new Set();
    }
}

// Plan, then run, after a Save. `opts` overrides the real nmcli/systemctl/conf (desk tests).
function apply(before, after, opts) {
    opts = opts || {};
    let active = null;                         // asked at most once, and only when a profile changed
    const isActive = opts.isActive || ((id) => (active = active || activeConnections()).has(id));
    const p = plan(before, after, {
        reboot: !!opts.reboot,
        isActive,
        conf: opts.conf !== undefined ? opts.conf : readConf()
    });
    p.notes.forEach(n => console.log('[netapply] ' + n));
    p.cmds.forEach(c => { console.log('[netapply] ' + c.join(' ')); (opts.run || run)(c); });
    return p;
}

module.exports = { snapshot, diff, profile, ipv4, parseActive, confSetsRole, readConf, plan, apply, SYNC_MARKER, HPLAYER2_CONF };
