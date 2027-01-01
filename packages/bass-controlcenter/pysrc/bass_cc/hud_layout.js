// KWin script for the Bass HUD (bass_cc/hud.py fills in @...@ and loads it).
// The HUD strip goes along the top of the second monitor and Discord gets the
// rest. When the HUD window goes away, even if it crashed, Discord goes back
// to where it was, unless the owner moved it meanwhile.
(function () {
  var OUT = @OUTPUT@, WANT_DISCORD = @DISCORD@, STRIP = @HEIGHT@;
  var HUD = "org.bass.hud", DISCORD = ["vesktop", "discord"];
  var held = null, ended = false;

  function screen() {
    for (var i = 0; i < workspace.screens.length; i++)
      if (workspace.screens[i].name === OUT) return workspace.screens[i];
    return null;
  }
  // the screen without the panels
  function area() {
    var s = screen();
    return s ? workspace.clientArea(KWin.MaximizeArea, s, workspace.currentDesktop) : null;
  }
  function near(a, b) {
    return Math.abs(a.x - b.x) < 3 && Math.abs(a.y - b.y) < 3 &&
      Math.abs(a.width - b.width) < 3 && Math.abs(a.height - b.height) < 3;
  }
  function copy(g) { return { x: g.x, y: g.y, width: g.width, height: g.height }; }
  function isDiscord(w) {
    return DISCORD.indexOf(String(w.resourceClass).toLowerCase()) >= 0 && w.normalWindow && !w.transient;
  }

  function placeHud(w) {
    var a = area();
    if (!a) return;
    w.noBorder = true;
    w.skipTaskbar = w.skipPager = w.skipSwitcher = true;
    w.frameGeometry = { x: a.x, y: a.y, width: a.width, height: STRIP };
  }
  function placeDiscord(w) {
    var a = area();
    // one window (the main one); a stream watched full screen is left alone
    if (!WANT_DISCORD || held || ended || !a || w.fullScreen) return;
    held = { w: w, max: w.maximizeMode, min: w.minimized, was: null, now: null };
    if (held.max) w.setMaximize(false, false);
    held.was = copy(w.frameGeometry);
    if (held.min) w.minimized = false;
    held.now = { x: a.x, y: a.y + STRIP, width: a.width, height: a.height - STRIP };
    w.frameGeometry = held.now;
  }
  function restore() {
    ended = true;
    if (!held) return;
    var h = held;
    held = null;
    if (!near(h.w.frameGeometry, h.now)) return;
    h.w.frameGeometry = h.was;
    if (h.max) h.w.setMaximize((h.max & 1) !== 0, (h.max & 2) !== 0);
    if (h.min) h.w.minimized = true;
  }
  function added(w) {
    if (!w) return;
    if (w.resourceClass === HUD) placeHud(w);
    else if (isDiscord(w)) placeDiscord(w);
  }

  workspace.windowAdded.connect(added);
  workspace.windowRemoved.connect(function (w) {
    if (!w) return;
    if (held && held.w === w) held = null;
    if (w.resourceClass === HUD) restore();
  });
  workspace.windowList().forEach(added);
})();
