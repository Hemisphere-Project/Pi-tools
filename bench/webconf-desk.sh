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
#   L  the sync channel: empty reads and saves as 1, `ssid=synclink-` is never written (the eth0
#      card switched to a wlan0 role wrote it), a non-channel is refused, a profile already on the
#      channel is not rewritten
#   M  a Save's log lines never carry a password: the hotspot PSK field is marked secret, and both
#      lines that print what the page sent go through utils.redact
#   N  a Save that removed an AP profile takes its address off the interface (pi-tools#t-083: a
#      card left sync with wlan0 holding 10.1.0.1): that one address, on that interface, before the
#      player restarts; never when a profile still there carries it, never an NM profile's (eth0),
#      never an address only setnet can render, never on a reboot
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

// The page's Save with some fields changed: every field sent, at the value shown unless changed.
function pageSave(c, changes) {
    const el = c.s.elements, v = {};
    for (const k of Object.keys(el)) v[k] = String(el[k].value());
    Object.assign(v, changes);
    for (const k of Object.keys(el)) el[k].apply(v[k]);
}
const ssid = (c, n) => (fs.readFileSync(path.join(c.w, n + E), 'utf8').match(/^ssid=.*$/m) || [''])[0];
// L1. an installer-made eth0 card (no wlan0 profile, no wifi/_disabled/): the field reads 1
c = card({ ['eth0-sync-STA' + E]: P('_disabled/eth0-sync-STA') });
check('L1 no wlan0 profile anywhere -> the channel reads 1', c.s.elements.syncchannel.value() === '1');
// L2. ... and the page's Save that makes it a wlan0 slave writes synclink-1, not synclink-
hush(); pageSave(c, { synciface: '1', syncmode: '1' }); talk();
check('L2 eth0 card -> wlan0 slave: ssid=synclink-1', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-1');
// L3. an emptied field saves as 1, never as `synclink-`
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA').replace('synclink-1', 'synclink-3') });
hush(); c.s.elements.syncchannel.apply(''); talk();
check('L3 empty -> synclink-1', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-1');
hush(); c.s.elements.syncchannel.apply('   '); c.s.elements.syncchannel.apply(undefined); talk();
check('L3 blank / missing -> still synclink-1', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-1');
// L4. a channel reaches the profile and the card's own templates
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA'),
           ['_disabled/wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP') });
hush(); c.s.elements.syncchannel.apply(' 4 '); talk();
check('L4 " 4 " -> synclink-4, in the profile and in _disabled/', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-4'
      && ssid(c, '_disabled/wlan0-sync-AP') === 'ssid=synclink-4');
// L5. what is not a channel is refused, the profile kept
hush(); for (const bad of ['a#b', 'x y', 'a-b', 'é', '123456789012345678901234']) c.s.elements.syncchannel.apply(bad); talk();
check('L5 "a#b" "x y" "a-b" "é" 24 chars -> refused, synclink-4 kept', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-4');
// L6. a profile already on the channel is not rewritten (a custom SSID survives a plain Save)
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA').replace('ssid=synclink-1', 'ssid=garden-sync-7') });
hush(); r = save(c, () => plainSave(c), { active: ['sync-sta-wlan0'] }); talk();
check('L6 plain Save on ssid=garden-sync-7: untouched, nothing run', ssid(c, 'wlan0-sync-STA') === 'ssid=garden-sync-7' && r.ran.length === 0);
// L7. a card the old bug left on `synclink-` reads 1, and its next Save repairs it
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA').replace('synclink-1', 'synclink-') });
check('L7 ssid=synclink- reads 1', c.s.elements.syncchannel.value() === '1');
hush(); pageSave(c, {}); talk();
check('L7 ... and a Save writes synclink-1', ssid(c, 'wlan0-sync-STA') === 'ssid=synclink-1');

// M1. redact: the element's `secret` flag, or a password-like name, masks the value; the rest stays
const { redact, isSecret } = require(path.join(root, 'webconf', 'utils.js'));
const panels = [{ elements: { hostname: {} } }, { elements: { wifipass: { secret: true }, 'wlan-off': {} } }];
const sent = { reboot: false, '0.hostname': 'player-07', '1.wifipass': 'hunter22', '1.wlan-off': '0', '3.syncchannel': '2' };
const logged = redact(sent, panels);
check('M1 1.wifipass -> <redacted>, the other fields as sent',
      logged['1.wifipass'] === '<redacted>' && logged['0.hostname'] === 'player-07' && logged['1.wlan-off'] === '0'
      && logged['3.syncchannel'] === '2' && logged.reboot === false && !JSON.stringify(logged).includes('hunter22'));
check('M1 the values sent are not changed', sent['1.wifipass'] === 'hunter22');
check('M1 a password-like name is masked with no flag (a panel added later)',
      isSecret('5.adminpass', []) && isSecret('2.psk', null) && !isSecret('3.syncchannel', []));
// M2. the real WIFI panel marks its password field secret
c = card({ ['wint-hotspot' + E]: '[connection]\nid=wint-hotspot\n[wifi-security]\npsk=hunter22\n' });
fs.copyFileSync(path.join(root, 'webconf', 'settings', '01-wifi.js'), path.join(c.t, 'webconf', 'settings', '01-wifi.js'));
const wifi = require(path.join(c.t, 'webconf', 'settings', '01-wifi.js'));
check('M2 01-wifi.js: wifipass is secret', wifi.elements.wifipass && wifi.elements.wifipass.secret === true);
// M3. webconf.js: every log line that prints what the page sent goes through the redaction
const wc = fs.readFileSync(path.join(root, 'webconf', 'webconf.js'), 'utf8').split('\n').filter(l => /console\.log/.test(l));
check('M3 `updated:` logs redact(values), the per-field line masks a secret',
      wc.some(l => /'updated: ', redact\(values/.test(l)) && wc.some(l => /'value:', isSecret\(key/.test(l))
      && !wc.some(l => /[(,]\s*values\s*\)/.test(l) || /'value:', value\)/.test(l)));

const FLUSH = 'ip -4 addr flush dev wlan0 to 10.1.0.1/32';
const isIp = (x) => x.startsWith('ip ');
// N1. wlan0 master -> no sync, from the page: 10.1.0.1 leaves wlan0, then the player restarts
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('1'); c.s.elements.syncmode.apply('0'); }, { active: ['eth0-dhcp'] }); talk();
check('N1 wlan0 master -> disable: flush 10.1.0.1 off wlan0, then the restart', r.ran.join(' | ') === FLUSH + ' | ' + RESTART);
check('N1 ... and a note names it', r.notes.some(n => /wlan0-sync-AP\.nmconnection removed: 10\.1\.0\.1 leaves wlan0/.test(n)));
// N2. wlan0 master -> wlan0 slave: the slave must not keep the address of the master it follows
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('1'); c.s.elements.syncmode.apply('1'); }, { active: ['eth0-dhcp'] }); talk();
check('N2 wlan0 master -> wlan0 slave: the flush, then the restart', fs.existsSync(path.join(c.w, 'wlan0-sync-STA' + E))
      && r.ran.join(' | ') === FLUSH + ' | ' + RESTART);
// N3. eth0 master -> no sync: an ethernet profile is NM's, its address leaves with it
c = card({ ['eth0-sync-AP' + E]: P('_disabled/eth0-sync-AP') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('0'); }); talk();
check('N3 eth0 master -> disable: no ip command', !r.ran.some(isIp) && r.ran.includes(RESTART));
// N4. wlan0 master -> eth0 master: 10.1.0.1 moves to eth0 (NM's) and leaves wlan0
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('0'); c.s.elements.syncmode.apply('2'); }, { active: ['eth0-dhcp'] }); talk();
check('N4 wlan0 master -> eth0 master: the flush names wlan0 only', r.ran.filter(isIp).join() === FLUSH);
// N5. another profile on wlan0 still carries 10.1.0.1 (two AP profiles, one removed): kept
const AP2 = P('_disabled/wlan0-sync-AP').replace('id=sync-ap-wlan0', 'id=sync-ap-wlan0-b');
c = card({ ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP'), ['wlan0-show-AP' + E]: AP2 });
hush(); r = save(c, () => fs.unlinkSync(path.join(c.w, 'wlan0-sync-AP' + E))); talk();
check('N5 the address still on a profile of that interface -> no flush', !r.ran.some(isIp));
// N6. the hotspot's AP profile removed: interface-name wins over the file name
const HOT = '[connection]\nid=hotspot\ntype=wifi\ninterface-name=wint\n[wifi]\nmode=ap\nssid=player-000\n[ipv4]\naddress1=10.0.0.1/16,10.0.0.1\nmethod=manual\n';
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['player-hotspot' + E]: HOT });
hush(); r = save(c, () => fs.unlinkSync(path.join(c.w, 'player-hotspot' + E))); talk();
check('N6 hotspot profile removed -> ip -4 addr flush dev wint to 10.0.0.1/32', r.ran.join(' | ') === 'ip -4 addr flush dev wint to 10.0.0.1/32');
// N7. what is not read exactly is never flushed: a {N} address, no address, a client profile
c = card({ ['wint-tok' + E]: HOT.replace('interface-name=wint\n', '').replace('10.0.0.1/16', '10.0.{N}.1/16'),
           ['wint-bare' + E]: HOT.replace('interface-name=wint\n', '').replace(/\[ipv4\][^]*$/, ''),
           ['wlan0-sync-STA' + E]: P('_disabled/wlan0-sync-STA') });
hush(); r = save(c, () => { for (const n of ['wint-tok', 'wint-bare', 'wlan0-sync-STA']) fs.unlinkSync(path.join(c.w, n + E)); }); talk();
check('N7 {N} token / no address / STA profile removed -> no ip command', !r.ran.some(isIp) && r.ran.includes(RESTART));
// N8. Save & Reboot: nothing (the boot starts from a bare interface)
c = card({ ['eth0-dhcp' + E]: P('eth0-dhcp'), ['wlan0-sync-AP' + E]: P('_disabled/wlan0-sync-AP') });
hush(); r = save(c, () => { c.s.elements.synciface.apply('1'); c.s.elements.syncmode.apply('0'); }, { reboot: true }); talk();
check('N8 master -> disable + reboot -> nothing', r.ran.length === 0);

console.log(`${ok} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
JS

echo
[ "$red" -eq 0 ] && echo "webconf-desk: green" || echo "webconf-desk: RED"
exit "$red"
