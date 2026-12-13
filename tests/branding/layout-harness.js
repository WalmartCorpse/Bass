// Runs a Plasma layout script against a mock of the Plasma scripting API and
// prints what it built as JSON. Usage: node layout-harness.js <script.js> <screens>
'use strict';
const fs = require('fs');
const vm = require('vm');

const [, , scriptPath, screens] = process.argv;
const panelList = [];
const desktopList = [];

class Widget {
  constructor(plugin) {
    this.plugin = plugin;
    this.config = {};
    this.currentConfigGroup = [];
  }
  writeConfig(key, value) {
    this.config[[...this.currentConfigGroup, key].join('/')] = value;
  }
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
