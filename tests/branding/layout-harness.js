// Runs a Plasma layout script (or a shell update script) against a mock of the
// Plasma scripting API and prints the panels and desktops as JSON.
// Usage: node layout-harness.js <script.js> <screens> [state.json]
// state.json: panels already there, in this harness's own output format
// ({"panels": [{location, screen, height, widgets: [{plugin, config}]}]}),
// for update scripts that change an existing desktop.
'use strict';
const fs = require('fs');
const vm = require('vm');

const [, , scriptPath, screens, statePath] = process.argv;
const panelList = [];
const desktopList = [];

let nextId = 1;
class Widget {
  constructor(plugin) {
    this.plugin = plugin;
    this.id = nextId++;
    this.config = {};
    this.currentConfigGroup = [];
  }
  get type() { return this.plugin; }
  writeConfig(key, value) {
    this.config[[...this.currentConfigGroup, key].join('/')] = value;
  }
  // like KConfig: values come back as stored (a StringList is "a,b,c")
  readConfig(key, def) {
    const k = [...this.currentConfigGroup, key].join('/');
    return Object.prototype.hasOwnProperty.call(this.config, k) ? this.config[k] : def;
  }
  reloadConfig() { this.reloaded = true; }
}
class Panel extends Widget {
  constructor() {
    super('panel');
    this.widgets = [];
    panelList.push(this);
  }
  addWidget(plugin) {
    const w = new Widget(plugin);
    this.widgets.push(w);
    return w;
  }
  get widgetIds() { return this.widgets.map((w) => w.id); }
  widgetById(id) { return this.widgets.find((w) => w.id === id); }
}
// (Plasma's containment.widgets() method is not mocked: `widgets` is the
// mock's own array. Update scripts use widgetIds/widgetById, as Plasma's own.)

if (statePath) {
  const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
  for (const sp of state.panels || []) {
    const p = new Panel();
    p.location = sp.location; p.screen = sp.screen; p.height = sp.height;
    for (const sw of sp.widgets || []) {
      const w = p.addWidget(sw.plugin);
      Object.assign(w.config, sw.config || {});
    }
  }
}

const n = parseInt(screens, 10);
for (let i = 0; i < n; i++) {
  const d = new Widget('desktop');
  d.screen = i;
  desktopList.push(d);
}

const sandbox = {
  Panel,
  screenCount: n,
  panels: () => panelList,
  desktops: () => desktopList,
  desktopsForActivity: () => desktopList,
  currentActivity: () => 'activity',
  gridUnit: 18,
  print: () => {},
};
vm.runInNewContext(fs.readFileSync(scriptPath, 'utf8'), sandbox, { filename: scriptPath });

process.stdout.write(JSON.stringify({
  panels: panelList.map((p) => ({
    location: p.location, screen: p.screen, height: p.height,
    widgets: p.widgets.map((w) => ({ plugin: w.plugin, config: w.config })),
  })),
  desktops: desktopList.map((d) => ({ screen: d.screen, wallpaperPlugin: d.wallpaperPlugin, config: d.config })),
}));
