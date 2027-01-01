// node tests/hud/layout.js <hud_layout.js>: the KWin script on a pretend KWin.
const fs = require("fs"), vm = require("vm"), assert = require("assert");
const text = fs.readFileSync(process.argv[2], "utf8");

function kwin(discord = true, screens = ["DP-1", "HDMI-A-1"]) {
  const on = { add: [], del: [] }, list = [];
  const outs = screens.map((name, i) => ({ name, area: { x: i * 2560, y: 0, width: 1920, height: 1036 } }));
  const workspace = {
    screens: outs, currentDesktop: {}, windowList: () => list.slice(),
    clientArea: (_opt, s) => s.area,
    windowAdded: { connect: f => on.add.push(f) }, windowRemoved: { connect: f => on.del.push(f) },
  };
  const k = {
    win(cls, more = {}) {
      const w = { resourceClass: cls, normalWindow: true, transient: false, fullScreen: false, minimized: false,
        maximizeMode: 0, frameGeometry: { x: 100, y: 100, width: 900, height: 700 },
        setMaximize(v, h) { this.maximizeMode = (v ? 1 : 0) | (h ? 2 : 0); }, ...more };
      return w;
    },
    add(w) { list.push(w); on.add.forEach(f => f(w)); return w; },
    del(w) { list.splice(list.indexOf(w), 1); on.del.forEach(f => f(w)); },
    there(w) { list.push(w); return w; },
    run() {
      vm.runInNewContext(text.replace("@OUTPUT@", '"HDMI-A-1"').replace("@DISCORD@", discord)
        .replace("@HEIGHT@", "72"), { workspace, KWin: { MaximizeArea: 2 } });
    },
  };
  return k;
}
const geo = w => JSON.stringify(Object.values(w.frameGeometry));
const WAS = "[100,100,900,700]", STRIP = "[2560,0,1920,72]", BELOW = "[2560,72,1920,964]";
let k, hud, d;

// the strip on top, Discord below, and back when the HUD closes
k = kwin(); d = k.there(k.win("vesktop")); k.run();
hud = k.add(k.win("org.bass.hud"));
assert.equal(geo(hud), STRIP); assert(hud.noBorder && hud.skipTaskbar);
assert.equal(geo(d), BELOW);
k.del(hud); assert.equal(geo(d), WAS);

// maximized and minimized come back as they were
k = kwin(); d = k.there(k.win("vesktop", { maximizeMode: 3, minimized: true })); k.run();
hud = k.add(k.win("org.bass.hud"));
assert(d.maximizeMode === 0 && !d.minimized); assert.equal(geo(d), BELOW);
k.del(hud); assert(d.maximizeMode === 3 && d.minimized);

// Discord opened later, by the HUD
k = kwin(); k.run(); hud = k.add(k.win("org.bass.hud")); d = k.add(k.win("vesktop")); assert.equal(geo(d), BELOW);
// a second Discord window (a popped out stream) is left alone
const pop = k.add(k.win("vesktop")); assert.equal(geo(pop), WAS);

// moved by the owner: stays where they put it
d.frameGeometry = { x: 5, y: 5, width: 500, height: 500 }; k.del(hud); assert.equal(geo(d), "[5,5,500,500]");

// closed during the game: nothing to put back, no error
k = kwin(); d = k.there(k.win("vesktop")); k.run(); hud = k.add(k.win("org.bass.hud")); k.del(d); k.del(hud);
// Discord opened after the game: not touched any more
assert.equal(geo(k.add(k.win("vesktop"))), WAS);

// not asked for, a full screen stream, other windows, dialogs: untouched
k = kwin(false); d = k.there(k.win("vesktop")); k.run(); k.add(k.win("org.bass.hud")); assert.equal(geo(d), WAS);
k = kwin(); const list = [k.win("vesktop", { fullScreen: true }), k.win("firefox"), k.win("vesktop", { transient: true }),
  k.win("steam_app_570", { fullScreen: true })].map(w => k.there(w));
k.run(); list.forEach(w => assert.equal(geo(w), WAS));

// the second screen unplugged
k = kwin(true, ["DP-1"]); d = k.there(k.win("vesktop")); k.run(); k.del(k.add(k.win("org.bass.hud"))); assert.equal(geo(d), WAS);
console.log("ok");
