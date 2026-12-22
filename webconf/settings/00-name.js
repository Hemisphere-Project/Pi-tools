const fs = require('fs');
const { getLine, replaceLine, bootPath } = require('../utils');

const settings = {
    'title': 'NAME',
    'elements': {}
};

const starterTxt = bootPath('starter.txt');

// The card's fixed number (/boot/id): shown beside the name, never edited here. hostrename adds it to
// the hostname and the hotspot name at boot; '' = none, or not a number from 1 to 999 (its own rule).
function fixedNumber() {
    let raw = '';
    try { raw = fs.readFileSync(bootPath('id'), 'utf8').replace(/[\0\s]/g, ''); } catch (err) { return ''; }
    return /^[0-9]{1,3}$/.test(raw) && parseInt(raw, 10) > 0 ? raw.padStart(3, '0') : '';
}

const hostLine = getLine('hostrename@', starterTxt);

if (hostLine && hostLine[0] !== '#') {
    settings.elements['hostname'] = {
        label: 'Name',
        field: 'text|15',
        legend: () => {
            const n = fixedNumber();
            return n ? 'N° <b>' + n + '</b>: this card\'s fixed number, added at the end of the name<br /><br />' : '<br /><br />';
        },
        value: () => { const l = getLine('hostrename@', starterTxt); return l ? l.split('@')[1].split('#')[0].trim() : ''; },
        apply: (value) => replaceLine('hostrename@', 'hostrename@' + value.trim(), starterTxt)
    };
}

module.exports = settings;
