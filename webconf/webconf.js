const express = require('express');
const http = require('http');
const socketIo = require('socket.io');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { Bonjour } = require('bonjour-service');
const bonjour = new Bonjour();
const { exec, bootPath, isSecret, redact } = require('./utils');
const { startDisco } = require('./disco');
const netapply = require('./netapply');

const app = express();
const server = http.createServer(app);
const io = socketIo(server);

const port = 4038;

// Load settings files
const settingsPath = path.join(__dirname, 'settings');
const settingsFiles = fs.readdirSync(settingsPath);


class Server {
    constructor(port) {
        this.port = port;
        this.settings = {};
        this.refresh();

        app.use('/disco', express.static(path.join(__dirname, 'www', 'disco')));
        app.use(express.static(path.join(__dirname, 'www')));

        // Start discovery service
        this.disco = startDisco(io, port);

        io.on('connection', (socket) => {
            console.log('Client connected');
            socket.emit('name', os.hostname());
            socket.emit('settings', this.getSettings());

            // Send existing discovered devices
            this.disco.sendAll(socket);

            socket.on('disconnect', () => {
                console.log('Client disconnected');
            });

            socket.on('update', (values) => {
                const wifiDir = bootPath('wifi');
                const before = netapply.snapshot(wifiDir);
                try {
                    exec('rw');
                    for (const [key, value] of Object.entries(values)) {
                        let [section, element] = key.split('.');
                        section = parseInt(section);
                        console.log('section:', section, 'element:', element, 'value:', isSecret(key, this.settings) ? '<redacted>' : value);
                        if (section in this.settings && element in this.settings[section].elements)
                            if (typeof this.settings[section].elements[element].apply === 'function') {
                                this.settings[section].elements[element].apply(value);
                                exec('sync');
                            }
                    }
                    exec('setnet');
                } finally {
                    exec('ro');
                }
                // Make live only what this Save changed (netapply.js). This used to end on
                // `nmcli c d eth0`, from when setnet only added profiles: take eth0 down so NM
                // re-picks its profile after a role switch. No profile is named `eth0`, so it
                // failed on every card; had it matched, a connection downed by hand stays
                // blocked from autoconnect until a reboot. setnet's authoritative store now does
                // the switch (the old role's profile leaves, NM drops it and autoconnects).
                netapply.apply(before, netapply.snapshot(wifiDir), { reboot: !!values.reboot });
                this.refresh();
                socket.emit('settings', this.getSettings());
                console.log('updated: ', redact(values, this.settings));   // never a password in the journal
                if (values.reboot) {
                    exec('reboot');
                }
            });
        });

        this.serverThread = null;
    }

    refresh() {
        this.settings = []

        for (const file of settingsFiles) {
            const settings = require(path.join(settingsPath, file));
            // check if settings.elements is not empty
            if (Object.keys(settings.elements).length) {
                this.settings.push(settings);
            }
        }
    }

    getSettings() {
        const sets = JSON.parse(JSON.stringify(this.settings));
        
        for (const i in sets) {
            for (const key in sets[i].elements) {
                if (typeof this.settings[i].elements[key].value === 'function') {
                    sets[i].elements[key].value = this.settings[i].elements[key].value();
                }
                if (typeof this.settings[i].elements[key].legend === 'function') {
                    sets[i].elements[key].legend = this.settings[i].elements[key].legend();
                }
                if (typeof sets[i].elements[key].apply === 'function') {
                    delete sets[i].elements[key].apply;
                }
            }
        }
        return sets;
    }


    start() {
        server.listen(this.port, () => {
            console.log(`Web server started on port ${this.port}`);
        });

        this.bonjourService = bonjour.publish({
            name: `webconf._${os.hostname()}._http._tcp.local.`,
            type: 'http',
            port: this.port,
            txt: {},
            host: `${os.hostname()}.local.`
        });
    }

    stop() {
        this.bonjourService.stop();
        this.disco.stop();
        server.close(() => {
            console.log('Web server stopped');
        });
    }
}

const serverInstance = new Server(port);
serverInstance.start();

process.on('SIGINT', () => {
    serverInstance.stop();
    process.exit();
});

// setInterval(() => {
//     const memoryUsage = process.memoryUsage();
//     console.log(`Memory Usage: 
//     RSS: ${(memoryUsage.rss / 1024 / 1024).toFixed(2)} MB, 
//     Heap Total: ${(memoryUsage.heapTotal / 1024 / 1024).toFixed(2)} MB, 
//     Heap Used: ${(memoryUsage.heapUsed / 1024 / 1024).toFixed(2)} MB`);
// }, 5000); // Logs every 5 seconds