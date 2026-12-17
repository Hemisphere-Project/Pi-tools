#!/usr/bin/env bash
# portal-desk — desk proof of the hotspot captive portal switch (pi-tools#t-079).
# Runs the real `network-tools/setnet` portal_reconcile() and reconcile_roles() against temp
# files: no dnsmasq, no NM, no root, no card. The installer's /etc/dnsmasq.conf is read from
# setup/installer.py itself, so "off = today's config byte-for-byte" is checked against the
# text the installer really writes. Proves the FILES and the unit calls, not the DNS answers:
# those are the rig's (dig on wint and on the sync address) and the phones' (pi-tools#t-080).
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
python3 -I - "$here/network-tools/setnet" "$here/setup/installer.py" <<'PY'
import ast, importlib.machinery, importlib.util, os, sys, tempfile
loader = importlib.machinery.SourceFileLoader('setnet', sys.argv[1])
spec = importlib.util.spec_from_loader('setnet', loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
m.rw_on = lambda: None; m.rw_off = lambda: None
m.syslog.syslog = lambda *a: None
ok = fail = 0
def check(name, cond):
    global ok, fail
    print(('PASS ' if cond else 'FAIL ') + name); ok += cond; fail += (not cond)

# The installer's main config, as hook_network_tools writes it
INSTALLER = None
for node in ast.walk(ast.parse(open(sys.argv[2]).read())):
    if isinstance(node, ast.Constant) and isinstance(node.value, str) and 'listen-address=10.0.0.1' in node.value:
        INSTALLER = node.value
check('the installer text found in setup/installer.py', INSTALLER is not None)
INSTALLER = INSTALLER or ''

calls = []; enabled = set()
def fake_run(cmd, check=False):
    calls.append(cmd)
    parts = cmd.split()
    if parts[:2] == ['systemctl', 'enable']: enabled.add(parts[-1])
    if parts[:2] == ['systemctl', 'disable']: enabled.discard(parts[-1])
    return 0, ''
class R:  # subprocess.run(['systemctl','is-enabled',...]) stand-in
    def __init__(self, rc): self.returncode = rc
m.run = fake_run
m.subprocess.run = lambda argv, **k: R(0 if argv[-1] in enabled else 1)
m.os.system = lambda c: calls.append(c) or 0
m.time.sleep = lambda s: None

def box(pitools=None, starter=None, wants=()):
    """A fresh fake root: the installer's dnsmasq.conf, optional pitools.txt / starter.txt."""
    d = tempfile.mkdtemp(); etc = os.path.join(d, 'etc'); os.makedirs(etc)
    m.DNSMASQ_CONF = os.path.join(etc, 'dnsmasq.conf'); m.DNSMASQ_SAVED = m.DNSMASQ_CONF + '.setnet-saved'
    m.PORTAL_CONF = os.path.join(etc, 'dnsmasq-portal.conf')
    open(m.DNSMASQ_CONF, 'w').write(INSTALLER)
    m.PITOOLS_TXT = [os.path.join(d, 'pitools.txt')]; m.STARTER_TXT = [os.path.join(d, 'starter.txt')]
    if pitools is not None: open(m.PITOOLS_TXT[0], 'w').write(pitools)
    if starter is not None: open(m.STARTER_TXT[0], 'w').write(starter)
    m.SYSTEMD_DIR = os.path.join(d, 'systemd')
    for w in wants:
        os.makedirs(os.path.join(m.SYSTEMD_DIR, 'multi-user.target.wants'), exist_ok=True)
        open(os.path.join(m.SYSTEMD_DIR, 'multi-user.target.wants', w), 'w').close()
    calls.clear(); enabled.clear()
    return d
def files(): return sorted(os.listdir(os.path.dirname(m.DNSMASQ_CONF)))
def main(): return open(m.DNSMASQ_CONF).read()
def portal(): return open(m.PORTAL_CONF).read()
WINT = {'ipv4.address1': '10.0.0.1/16,10.0.0.1', 'wifi.ssid': 'player-000'}
ON = '[network]\nhotspot = yes\nhotspot_portal = yes\n'

# A. off and never on — no pitools.txt, the key absent, `no`: nothing written, nothing called
for label, p in (('no pitools.txt', None), ('key absent', '[network]\nhotspot = yes\n'),
                 ('= no', '[network]\nhotspot_portal = no\n')):
    box(p)
    r = m.portal_reconcile(WINT)
    check(f'A off ({label}): nothing changed', r is False and main() == INSTALLER and files() == ['dnsmasq.conf'])
    check(f'A off ({label}): no systemctl call', calls == [])

# B. on: the hotspot moves to its own instance, the sync lines stay
box(ON)
check('B on: reports a change', m.portal_reconcile(WINT) is True)
mc, pc = main(), portal()
check('B on: the original is saved byte-for-byte', open(m.DNSMASQ_SAVED).read() == INSTALLER)
check('B main: marked as setnet\'s', mc.startswith(m.PORTAL_MARK))
check('B main: hotspot address gone', 'listen-address=10.0.0.1\n' not in mc and 'dhcp-range=10.0.0.' not in mc)
sync = [l for l in INSTALLER.splitlines() if l and '10.0.0.' not in l]
check('B main: every other line of the original kept, in order', [l for l in mc.splitlines() if l in sync] == sync)
check('B main: off wint, bound per address', mc.endswith('except-interface=wint\nbind-dynamic\n'))
check('B main: no wildcard address', 'address=/' not in mc)
pl = pc.splitlines()
for want in ('interface=wint', 'except-interface=lo', 'bind-dynamic', 'no-resolv', 'no-hosts',
             'address=/#/10.0.0.1', 'address=/mask.icloud.com/', 'address=/mask-h2.icloud.com/',
             'dhcp-range=10.0.0.2,10.0.0.99,255.255.255.0,12h',
             'dhcp-leasefile=/var/lib/dnsmasq/dnsmasq-portal.leases'):
    check(f'B portal: {want}', want in pl)
check('B portal: Private Relay before the wildcard', pl.index('address=/mask.icloud.com/') < pl.index('address=/#/10.0.0.1'))
check('B portal: no sync address, no option 114', '10.1.' not in pc and '114' not in pc and 'dhcp-option' not in pc)
check('B portal: not in /etc/dnsmasq.d (the main instance reads that)', 'dnsmasq.d' not in m.PORTAL_CONF)
check('B on: the portal unit enabled', calls == ['systemctl enable dnsmasq-portal.service'])

# C. second boot, still on: idempotent, no write, no new enable
calls.clear()
check('C on again: no change', m.portal_reconcile(WINT) is False and main() == mc and portal() == pc)
check('C on again: no systemctl call', calls == [])

# D. switch off after on: the installer's file back byte-for-byte, the portal gone
open(m.PITOOLS_TXT[0], 'w').write('[network]\nhotspot_portal = no\n'); calls.clear()
check('D off: reports a change', m.portal_reconcile(WINT) is True)
check('D off: dnsmasq.conf == the installer\'s, byte-for-byte', main() == INSTALLER)
check('D off: portal config and saved copy removed', files() == ['dnsmasq.conf'])
check('D off: the portal unit disabled', calls == ['systemctl disable --now dnsmasq-portal.service'] and not enabled)
check('D off again: nothing to do', m.portal_reconcile(WINT) is False)

# E. an uplink shared to the hotspot keeps it off — starter.txt or an enabled unit; a comment does not
for label, st, w in (('starter.txt', 'setnet\nuplink-fwd@eth0\n', ()), ('enabled unit', 'setnet\n', ('uplink-fwd@eth0.service',))):
    box(ON, st, w)
    check(f'E uplink-fwd ({label}): off', m.portal_reconcile(WINT) is False and main() == INSTALLER and files() == ['dnsmasq.conf'])
box(ON, 'setnet\n# uplink-fwd@eth0\n')
check('E a commented uplink-fwd line does not count', m.portal_reconcile(WINT) is True)
# …and an uplink added while on turns it off
open(m.STARTER_TXT[0], 'a').write('uplink-fwd@eth0\n')
check('E uplink added while on: back to the installer\'s file', m.portal_reconcile(WINT) is True and main() == INSTALLER)

# F. no AP on wint: off, even with the switch on
box(ON)
check('F no wint AP: off', m.portal_reconcile(None) is False and files() == ['dnsmasq.conf'])

# G. spelling: YES on; a pitools.txt that does not parse: off, logged
box('[network]\nhotspot_portal = YES\n'); check('G `YES` turns it on', m.portal_reconcile(WINT) is True)
box('hotspot_portal = yes\n');           check('G no [network] header: off', m.portal_reconcile(WINT) is False)

# H. the saved copy lost while on: off still gives the hotspot its DNS/DHCP back
box(ON); m.portal_reconcile(WINT); os.remove(m.DNSMASQ_SAVED)
open(m.PITOOLS_TXT[0], 'w').write('[network]\n'); m.portal_reconcile(WINT)
hl = main().splitlines()
check('H rebuilt: hotspot address and range back', 'listen-address=10.0.0.1' in hl and 'dhcp-range=10.0.0.2,10.0.0.99,255.255.255.0,12h' in hl)
check('H rebuilt: sync lines kept, setnet\'s lines gone', all(l in hl for l in sync) and 'bind-dynamic' not in hl and not main().startswith('#'))
check('H rebuilt: same lines as the installer\'s', sorted(l for l in hl if l) == sorted(l for l in INSTALLER.splitlines() if l))

# I. a non-default hotspot address follows the profile
box(ON)
open(m.DNSMASQ_CONF, 'w').write(INSTALLER.replace('10.0.0.', '10.0.9.'))
m.portal_reconcile({'ipv4.address1': '10.0.9.1/16,10.0.9.1'})
check('I custom address: wildcard and range follow the profile', 'address=/#/10.0.9.1' in portal() and 'dhcp-range=10.0.9.2' in portal() and 'listen-address=10.0.9.1\n' not in main())

# J. reconcile_roles: the unit calls around dnsmasq, off = exactly today's sequence
m.configured_ap_ifaces = lambda: {'wint'}; m.present_ifaces = lambda: {'wint', 'eth0', 'lo'}
m.apply_ap = lambda iface, prof: False
m.scan_active_profiles = lambda: ({'wint': (WINT, '/x/wint-hotspot.nmconnection')}, set())
box('[network]\n'); m.reconcile_roles()
check('J off: the boot sequence of today', [c for c in calls if c.startswith('systemctl')] == ['systemctl start hostapd@wint', 'systemctl restart dnsmasq'])
box(ON); m.reconcile_roles()
sc = [c for c in calls if c.startswith('systemctl')]
check('J on: enable, then the main dnsmasq restarted before the portal', sc == ['systemctl start hostapd@wint', 'systemctl enable dnsmasq-portal.service', 'systemctl restart dnsmasq', 'systemctl restart dnsmasq-portal.service'])
calls.clear(); m.reconcile_roles()
check('J on, next boot: both restarted, no enable', [c for c in calls if c.startswith('systemctl')] == ['systemctl start hostapd@wint', 'systemctl restart dnsmasq', 'systemctl restart dnsmasq-portal.service'])
# the AP profile removed while on: the no-AP branch takes the portal down and restarts dnsmasq
m.scan_active_profiles = lambda: ({}, set()); calls.clear(); m.reconcile_roles()
sc = [c for c in calls if c.startswith('systemctl')]
check('J AP gone while on: portal disabled, dnsmasq restarted on the installer\'s file',
      'systemctl disable --now dnsmasq-portal.service' in sc and sc[-1] == 'systemctl restart dnsmasq' and main() == INSTALLER)
m.configured_ap_ifaces = lambda: set(); box(ON); m.reconcile_roles()
check('J no AP, never on: no dnsmasq call (as today)', not [c for c in calls if 'dnsmasq' in c])

print(f'\n{ok} passed, {fail} failed')
sys.exit(1 if fail else 0)
PY
