import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gio from 'gi://Gio';
import Soup from 'gi://Soup?version=3.0';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import {QuickMenuToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const API_BASE = 'http://127.0.0.1:41880/api/monitor-sync';

const INTENSITY_PRESETS = [
    {
        name: 'subtle',
        label: 'Subtle',
        brightness: 0.65,
        smoothing: 0.28,
        decay_smoothing: 0.40,
        saturation_boost: 1.20,
        anti_flicker: true,
        deadband: 4.0,
    },
    {
        name: 'moderate',
        label: 'Moderate',
        brightness: 0.85,
        smoothing: 0.50,
        decay_smoothing: 0.65,
        saturation_boost: 1.35,
        anti_flicker: true,
        deadband: 3.0,
    },
    {
        name: 'high',
        label: 'High',
        brightness: 1.0,
        smoothing: 0.70,
        decay_smoothing: 0.85,
        saturation_boost: 1.45,
        anti_flicker: true,
        deadband: 2.5,
    },
    {
        name: 'intense',
        label: 'Intense',
        brightness: 1.0,
        smoothing: 0.92,
        decay_smoothing: 0.95,
        saturation_boost: 1.75,
        anti_flicker: false,
        deadband: 1.0,
    },
];

function _launchLumis(hidden = false) {
    const args = hidden ? ['--hidden'] : [];
    const desktopId = 'uk.encrustace.lumis.desktop';
    const appInfo = Gio.DesktopAppInfo.new(desktopId);
    if (!hidden && appInfo) {
        appInfo.launch([], null);
        return;
    }
    try {
        Gio.Subprocess.new(
            ['flatpak', 'run', 'uk.encrustace.lumis', ...args],
            Gio.SubprocessFlags.NONE
        );
    } catch (_e) {
        try {
            Gio.Subprocess.new(['lumis', ...args], Gio.SubprocessFlags.NONE);
        } catch (_ignored) {}
    }
}

const LumisToggle = GObject.registerClass(
class LumisToggle extends QuickMenuToggle {
    _init() {
        super._init({
            title: 'Lumis',
            subtitle: 'Offline',
            iconName: 'display-brightness-symbolic',
            toggleMode: true,
        });

        this._session = new Soup.Session({timeout: 1});
        this._cachedConfig = null;
        this._running = false;
        this._online = false;
        this._updating = false;
        this._launching = false;
        this._waitTimerId = 0;
        this._waitAttempts = 0;

        this.menu.setHeader('display-brightness-symbolic', 'Lumis', 'Monitor Sync');

        this._intensityItems = new Map();
        const section = new PopupMenu.PopupMenuSection();
        for (const preset of INTENSITY_PRESETS) {
            const item = new PopupMenu.PopupMenuItem(preset.label);
            item.connect('activate', () => this._setIntensity(preset));
            section.addMenuItem(item);
            this._intensityItems.set(preset.name, item);
        }
        this.menu.addMenuItem(section);
        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

        const openItem = new PopupMenu.PopupMenuItem('Open Lumis');
        openItem.connect('activate', () => {
            if (this._online)
                this._requestJson('POST', '/show');
            else
                this._launchAndPoll(false);
        });
        this.menu.addMenuItem(openItem);

        this._quitItem = new PopupMenu.PopupMenuItem('Quit Lumis');
        this._quitItem.connect('activate', () => {
            this._clearWaitTimer();
            this._launching = false;
            this._requestJson('POST', '/quit', null, () => {
                this._applyState(null);
            });
        });
        this.menu.addMenuItem(this._quitItem);

        this.connect('clicked', () => this._onToggleClicked());
        this.menu.connect('open-state-changed', (_menu, isOpen) => {
            if (isOpen)
                this._refresh();
        });
        this._refresh();
    }

    _requestJson(method, path, body = null, callback = null) {
        const msg = Soup.Message.new(method, `${API_BASE}${path}`);
        if (!msg) {
            if (callback) callback(null);
            return;
        }
        if (body !== null) {
            const encoded = new TextEncoder().encode(JSON.stringify(body));
            msg.set_request_body_from_bytes(
                'application/json',
                new GLib.Bytes(encoded)
            );
        }
        this._session.send_and_read_async(
            msg,
            GLib.PRIORITY_DEFAULT,
            null,
            (session, res) => {
                try {
                    const bytes = session.send_and_read_finish(res);
                    if (msg.get_status() < 200 || msg.get_status() >= 300) {
                        if (callback) callback(null);
                        return;
                    }
                    const text = new TextDecoder().decode(bytes.get_data());
                    const parsed = JSON.parse(text);
                    if (callback) callback(parsed);
                } catch (_e) {
                    if (callback) callback(null);
                }
            }
        );
    }

    _applyState(status, config = null) {
        this._updating = true;
        if (!status) {
            this._online = false;
            this._running = false;
            this.checked = false;
            this.subtitle = 'Offline';
            this._quitItem.visible = false;
            for (const item of this._intensityItems.values())
                item.setOrnament(PopupMenu.Ornament.NONE);
        } else {
            this._online = true;
            this._quitItem.visible = true;
            this._running = Boolean(status.running);
            this.checked = this._running;
            this.subtitle = this._running
                ? `${Math.round(status.fps || 0)} FPS`
                : 'Stopped';
            if (config)
                this._cachedConfig = config;
            const activeIntensity = this._cachedConfig?.intensity ?? 'high';
            for (const [name, item] of this._intensityItems.entries()) {
                item.setOrnament(
                    name === activeIntensity
                        ? PopupMenu.Ornament.DOT
                        : PopupMenu.Ornament.NONE
                );
            }
        }
        this._updating = false;
    }

    _clearWaitTimer() {
        if (this._waitTimerId !== 0) {
            GLib.Source.remove(this._waitTimerId);
            this._waitTimerId = 0;
        }
    }

    _launchAndPoll(hidden = true) {
        if (this._launching)
            return;
        this._launching = true;
        this._waitAttempts = 0;
        this._updating = true;
        this.checked = false;
        this.subtitle = 'Starting…';
        this._updating = false;
        _launchLumis(hidden);

        this._clearWaitTimer();
        this._waitTimerId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 450, () => {
            this._waitAttempts += 1;
            this._requestJson('GET', '/status', null, status => {
                if (status) {
                    this._launching = false;
                    this._clearWaitTimer();
                    this._requestJson('GET', '/config', null, config => {
                        this._applyState(status, config);
                    });
                } else if (this._waitAttempts >= 15) {
                    this._launching = false;
                    this._clearWaitTimer();
                    this._applyState(null);
                }
            });
            return GLib.SOURCE_CONTINUE;
        });
    }

    _refresh() {
        if (this._launching)
            return;
        this._requestJson('GET', '/status', null, status => {
            if (!status) {
                this._applyState(null);
                return;
            }
            this._requestJson('GET', '/config', null, config => {
                this._applyState(status, config);
            });
        });
    }

    _onToggleClicked() {
        if (this._updating || this._launching)
            return;
        if (!this._online) {
            this._launchAndPoll(true);
            return;
        }
        const endpoint = this._running ? '/stop' : '/start';
        this._updating = true;
        this.subtitle = this._running ? 'Stopping…' : 'Starting…';
        this._updating = false;
        this._requestJson('POST', endpoint, null, status => {
            this._applyState(status);
        });
    }

    _setIntensity(preset) {
        if (!this._online || !this._cachedConfig) {
            this._launchAndPoll(false);
            return;
        }
        const nextConfig = {
            ...this._cachedConfig,
            intensity: preset.name,
            brightness: preset.brightness,
            smoothing: preset.smoothing,
            decay_smoothing: preset.decay_smoothing,
            saturation_boost: preset.saturation_boost,
            anti_flicker: preset.anti_flicker,
            deadband: preset.deadband,
        };
        this._requestJson('POST', '/config', nextConfig, updated => {
            if (updated) {
                this._cachedConfig = updated;
                this._refresh();
            }
        });
    }

    destroy() {
        this._clearWaitTimer();
        if (this._session) {
            this._session.abort();
            this._session = null;
        }
        super.destroy();
    }
});

const LumisIndicator = GObject.registerClass(
class LumisIndicator extends SystemIndicator {
    _init() {
        super._init();
        this._toggle = new LumisToggle();
        this.quickSettingsItems.push(this._toggle);
    }

    destroy() {
        this.quickSettingsItems.forEach(item => item.destroy());
        super.destroy();
    }
});

export default class LumisExtension extends Extension {
    enable() {
        this._indicator = new LumisIndicator();
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
    }

    disable() {
        this._indicator?.destroy();
        this._indicator = null;
    }
}
