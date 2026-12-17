#!/usr/bin/env bash
# webconf-desk — desk proof of what a webconf Save makes live (pi-tools#t-081). Runs the real
# webconf code (settings/03-sync.js, netapply.js) against temp boot folders, with nmcli and
# systemctl recorded, never run: no NM, no root, no card, no player.
#
#   J  a Save makes live only what it changed: a plain Save runs nothing (no nmcli at all, and
#      the SYNC panel re-stamps nothing); a profile changed in place is re-activated only when it
#      is the active connection, never an AP; a role switch is left to setnet + NM (the removed
#      profile's deactivation); nothing anywhere takes a connection down
#   K  a Save that changed the SYNC role (a marker added, removed or changed) restarts the running
#      player, after the network commands and without blocking; not when /boot/hplayer2.conf
#      [sync] role decides the role (the page says so), not on a plain Save, not on a reboot
#
# Proves the RULES, not NetworkManager: that NM 1.14 deactivates a removed profile without an
# autoconnect block and autoconnects the next one is a reading of its source (nm-policy.c), and
# what a real Save does to a wired technician's link, and whether a restarted player finds its
# group on the new network, are the bench card's to show.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
red=0

echo "── webconf Save"
node - "$here" <<'JS' || red=1
const fs = require('fs'), os = require('os'), path = require('path');
const root = process.argv[2];
let ok = 0, fail = 0;
function check(name, cond) { console.log((cond ? 'PASS ' : 'FAIL ') + name); cond ? ok++ : fail++; }
const E = '.nmconnection';
const P = (n) => fs.readFileSync(path.join(root, 'network-tools', 'profiles', n + E), 'utf8');
// A throwaway checkout: the real webconf files, a utils.js whose bootPath points at a temp boot
// partition (exec still real: the SYNC switch's rm/cp), and the shipped profiles folder.
function card(bootWifi) {
    const t = fs.mkdtempSync(path.join(os.tmpdir(), 'wcdesk-'));
    fs.mkdirSync(path.join(t, 'webconf', 'settings'), { recursive: true });
    fs.copyFileSync(path.join(root, 'webconf', 'settings', '03-sync.js'), path.join(t, 'webconf', 'settings', '03-sync.js'));
    fs.copyFileSync(path.join(root, 'webconf', 'netapply.js'), path.join(t, 'webconf', 'netapply.js'));
    fs.writeFileSync(path.join(t, 'webconf', 'utils.js'),
        `const real = require(${JSON.stringify(path.join(root, 'webconf', 'utils.js'))});\n` +
        `module.exports = Object.assign({}, real, { bootPath: (...p) => require('path').join(${JSON.stringify(path.join(t, 'boot'))}, ...p) });\n`);
    fs.cpSync(path.join(root, 'network-tools', 'profiles'), path.join(t, 'network-tools', 'profiles'), { recursive: true });
    const w = path.join(t, 'boot', 'wifi');
    fs.mkdirSync(w, { recursive: true });
    for (const [n, c] of Object.entries(bootWifi)) {
        fs.mkdirSync(path.dirname(path.join(w, n)), { recursive: true });
        fs.writeFileSync(path.join(w, n), c);
    }
    return { t, w, s: require(path.join(t, 'webconf', 'settings', '03-sync.js')),
             n: require(path.join(t, 'webconf', 'netapply.js')) };
}
// What the page sends at a plain Save: every SYNC field, at the value the panel shows.
function plainSave(c) {
    const el = c.s.elements, v = {};
    for (const k of Object.keys(el)) v[k] = String(el[k].value());
    for (const k of Object.keys(el)) el[k].apply(v[k]);
}
// webconf's Save, around the panel: snapshot, apply, (setnet), snapshot, netapply.
function save(c, applyFn, opts) {
    const before = c.n.snapshot(c.w);
    applyFn();
    const ran = [];
    let asked = 0;
    const active = new Set((opts && opts.active) || []);
    const p = c.n.apply(before, c.n.snapshot(c.w), Object.assign({ reboot: false, conf: '' }, opts || {}, {
        isActive: (id) => { asked++; return active.has(id); },
        run: (argv) => ran.push(argv.join(' ')) }));
    return { ran, asked, notes: p.notes };
}
const quietLog = console.log, quietErr = console.error;
function hush() { console.log = () => {}; console.error = () => {}; }
function talk() { console.log = quietLog; console.error = quietErr; }

// J1. webconf.js no longer downs a connection, and nothing it runs does
const code = ['webconf.js', 'netapply.js', 'settings/03-sync.js']
    .map(f => fs.readFileSync(path.join(root, 'webconf', f), 'utf8')).join('\n')
    .split('\n').filter(l => !/^\s*\/\//.test(l));                 // code lines, not comments
check('J1 no code line runs nmcli down/disconnect (`nmcli c d eth0` is gone)',
      !code.some(l => /nmcli/.test(l) && /\bc d\b|\bdown\b|disconnect|'d'/.test(l)));
// J2. a plain Save on an eth0 slave: the panel re-stamps nothing, NM is not asked anything
let c = card({ ['eth0-sync-STA' + E]: P('_disabled/eth0-sync-STA') + '# tuned on site\n' });
hush(); let r = save(c, () => plainSave(c), { active: ['sync-sta-eth0'] }); talk();
check('J2 plain Save, eth0 slave: no command, nmcli not even asked', r.ran.length === 0 && r.asked === 0);
check('J2 ... and the tuned profile is untouched', fs.readFileSync(path.join(c.w, 'eth0-sync-STA' + E), 'utf8').endsWith('# tuned on site\n'));
// J3. same on a wlan0 master with eth0-dhcp: nothing
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP').replace('channel=6', 'channel=11') });
hush(); r = save(c, () => plainSave(c), { active: ['eth0-dhcp'] }); talk();
check('J3 plain Save, wlan0 master: no command, the AP keeps channel=11',
      r.ran.length === 0 && fs.readFileSync(path.join(c.w, 'wlan0-sync-AP' + E), 'utf8').includes('channel=11'));
// J4. a role card missing a profile its role needs (no eth0-dhcp) is still repaired by a Save
c = card({ ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA') });
hush(); save(c, () => plainSave(c)); talk();
check('J4 wlan0 slave with no eth0-dhcp: the Save stamps it back', fs.existsSync(path.join(c.w, 'eth0-dhcp' + E)));
// J5. role switch eth0-dhcp -> eth0 master: files swap, no nmcli (the removed profile is NM's to drop)
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('2'); }, { active: ['eth0-dhcp'] }); talk();
check('J5 role switch: eth0-sync-AP in, eth0-dhcp out', fs.existsSync(path.join(c.w, 'eth0-sync-AP' + E)) && !fs.existsSync(path.join(c.w, 'eth0-dhcp' + E)));
check('J5 ... and no nmcli command', !r.ran.some(x => x.startsWith('nmcli')));
// J6. a changed profile that is the active connection is re-activated, by id, without waiting
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => fs.appendFileSync(path.join(c.w, 'eth0-dhcp' + E), '\n[ethernet]\nmtu=1400\n'), { active: ['eth0-dhcp'] }); talk();
check('J6 changed + active -> nmcli --wait 0 connection up id eth0-dhcp',
      r.ran.length === 1 && r.ran[0] === 'nmcli --wait 0 connection up id eth0-dhcp');
// J7. ... not when it is not active (NM reads the new file at its next activation)
hush(); r = save(c, () => fs.appendFileSync(path.join(c.w, 'eth0-dhcp' + E), '# again\n'), { active: [] }); talk();
check('J7 changed, not active -> nothing', r.ran.length === 0 && r.asked === 1);
// J8. a changed AP profile (hotspot password, AP channel) is never handed to nmcli
c = card({ ['wint-hotspot' + E]: '[connection]\nid=wint-hotspot\ntype=wifi\n[wifi]\nmode=ap\nssid=x\n[wifi-security]\npsk=aaaaaaaa\n' });
hush(); r = save(c, () => fs.writeFileSync(path.join(c.w, 'wint-hotspot' + E), '[connection]\nid=wint-hotspot\ntype=wifi\n[wifi]\nmode=ap\nssid=x\n[wifi-security]\npsk=bbbbbbbb\n'), { active: ['wint-hotspot'] }); talk();
check('J8 changed AP profile -> nothing (setnet restarts hostapd)', r.ran.length === 0);
// J9. Save & Reboot runs nothing (the boot applies it)
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => fs.appendFileSync(path.join(c.w, 'eth0-dhcp' + E), '# x\n'), { active: ['eth0-dhcp'], reboot: true }); talk();
check('J9 reboot asked -> nothing', r.ran.length === 0);
// J10. terse nmcli output: escaped names come back whole
check('J10 parseActive unescapes', c.n.parseActive('eth0-dhcp\nsite\\:lan\n').has('site:lan'));


const RESTART = 'systemctl --no-block try-restart hplayer2@*.service';
// K1. eth0-dhcp -> eth0 master: the player restarts, once
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('2'); }); talk();
check('K1 role switch -> the player restarts (no-block, try-restart)', r.ran.length === 1 && r.ran[0] === RESTART);
// K2. eth0 master -> back to no sync: a marker removed is a role change too
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('0'); }); talk();
check('K2 master -> disable -> restart', r.ran.length === 1 && r.ran[0] === RESTART);
// K3. a slave's new channel (marker changed in place, active): re-activated first, then the player
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA') });
hush(); r = save(c, () => fs.writeFileSync(path.join(c.w, 'wlan0-sync-STA' + E),
    P('_disabled/wlan0-sync-STA').replace('ssid=synclink-1', 'ssid=synclink-4')), { active: ['sync-sta-wlan0', 'eth0-dhcp'] }); talk();
check('K3 slave channel: nmcli up sync-sta-wlan0, then the restart',
      r.ran.join(' | ') === 'nmcli --wait 0 connection up id sync-sta-wlan0 | ' + RESTART);
// K4. /boot/hplayer2.conf [sync] role decides: no restart, a note says why
const CONF = '[player]\nprofile = biennale\n\n[sync]\niface = eth0\nRole: master   ; the wall master\n';
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('1'); }, { conf: CONF }); talk();
check('K4 conf sets the role -> no restart, a note', r.ran.length === 0 && /hplayer2\.conf \[sync\] role decides/.test(r.notes.join()));
// K5. a conf with [sync] but no role (wall = yes only), or a role elsewhere: the markers decide -> restart
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('1'); },
                { conf: '[sync]\nwall = yes\n# role = master\n[player]\nrole = x\n' }); talk();
check('K5 conf without [sync] role -> restart', r.ran.length === 1 && r.ran[0] === RESTART);
// K6. plain Save on a sync card, and a role switch with Save & Reboot: no restart
c = card({ ['eth0-sync-AP' + E]: P('_disabled/eth0-sync-AP') });
hush(); r = save(c, () => plainSave(c)); talk();
check('K6 plain Save on a master -> no restart', r.ran.length === 0);
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('1'); }, { reboot: true }); talk();
check('K6 role switch + reboot -> no restart (the boot does it)', r.ran.length === 0);
// K7. a non-marker profile changing (the hotspot password) is not a role change
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp') });
hush(); r = save(c, () => fs.writeFileSync(path.join(c.w, 'wint-hotspot' + E), '[connection]\nid=wint-hotspot\ntype=wifi\n[wifi]\nmode=ap\n')); talk();
check('K7 a non-sync profile added -> no restart', r.ran.length === 0);
// K8. the page says what a SYNC change does, and when the conf decides instead
const conf = path.join(c.t, 'hplayer2.conf');
process.env.HPLAYER2_CONF = conf;
for (const k of Object.keys(require.cache)) if (k.startsWith(c.t)) delete require.cache[k];
const s2 = require(path.join(c.t, 'webconf', 'settings', '03-sync.js'));
check('K8 legend, no conf: the player restarts', /player restarts/.test(s2.elements.syncmode.legend()));
fs.writeFileSync(conf, CONF);
check('K8 legend, conf with a role: names the conf', s2.elements.syncmode.legend().startsWith(conf + ' sets this player'));
delete process.env.HPLAYER2_CONF;

console.log(`${ok} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
JS

echo
[ "$red" -eq 0 ] && echo "webconf-desk: green" || echo "webconf-desk: RED"
exit "$red"
