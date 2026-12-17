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
//
// A Save that changed nothing runs nothing. A Save & Reboot runs nothing either — the boot
// applies it all.

const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const EXT = '.nmconnection';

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

// The keyfile fields this needs: id (NM falls back to the file name), type, wifi mode.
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
    return {
        id: d['connection.id'] || (name || '').replace(/\.nmconnection$/, ''),
        type: d['connection.type'] || '',
        mode: d['wifi.mode'] || ''
    };
}

// Names out of `nmcli -t -f NAME connection show --active` (terse mode escapes ':' and '\').
function parseActive(out) {
    return new Set(String(out || '').split('\n').filter(Boolean)
        .map(l => l.replace(/\\(.)/g, '$1')));
}

// What to run after a Save, from the /boot/wifi snapshots taken before it and after setnet.
//   ctx.reboot    the Save asked for a reboot: run nothing
//   ctx.isActive  id -> true when that connection is active now (asked only for a changed profile)
// Returns { cmds: [argv...], notes: [string...] }.
function plan(before, after, ctx) {
    const cmds = [], notes = [];
    if (ctx.reboot) return { cmds, notes };
    const d = diff(before, after);

    for (const name of d.changed) {
        const now = profile(after[name], name), was = profile(before[name], name);
        if (now.type === 'wifi' && now.mode === 'ap') continue;     // hostapd's, via setnet
        if (!(ctx.isActive(now.id) || (was.id !== now.id && ctx.isActive(was.id)))) continue;
        cmds.push(['nmcli', '--wait', '0', 'connection', 'up', 'id', now.id]);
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

// Plan, then run, after a Save. `opts` overrides the real nmcli (desk tests).
function apply(before, after, opts) {
    opts = opts || {};
    let active = null;                         // asked at most once, and only when a profile changed
    const isActive = opts.isActive || ((id) => (active = active || activeConnections()).has(id));
    const p = plan(before, after, { reboot: !!opts.reboot, isActive });
    p.notes.forEach(n => console.log('[netapply] ' + n));
    p.cmds.forEach(c => { console.log('[netapply] ' + c.join(' ')); (opts.run || run)(c); });
    return p;
}

module.exports = { snapshot, diff, profile, parseActive, plan, apply };
