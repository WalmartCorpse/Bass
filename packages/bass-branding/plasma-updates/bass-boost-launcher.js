// Bass 1.3: the Bass Boost button (org.bass.boost-toggle.desktop) right after
// the Control Center in the taskbar, for desktops made before 1.3 (the Bass
// layout script only runs on a new user's first Plasma start).
//
// plasmashell runs every script in
// /usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/ once per
// user, at its next start, and records it in plasmashellrc [Updates]
// performed (plasma-workspace shell/scripting/scriptengine.cpp,
// pendingUpdateScripts). It also runs after a new user's layout, which
// already has the button: then, and whenever the button is already pinned or
// the Control Center is not pinned (the owner unpinned it), it does nothing.

var CC = "applications:org.bass.controlcenter.desktop";
var BOOST = "applications:org.bass.boost-toggle.desktop";

function asList(v) {
    if (v === undefined || v === null || v === "") {
        return [];
    }
    if (typeof v === "string") {
        return v.split(",");
    }
    var out = [];
    for (var i = 0; i < v.length; i++) {
        out.push(String(v[i]));
    }
    return out;
}

var ps = panels();
for (var p = 0; p < ps.length; p++) {
    var ids = ps[p].widgetIds;
    for (var i = 0; i < ids.length; i++) {
        var w = ps[p].widgetById(ids[i]);
        if (w.type !== "org.kde.plasma.icontasks" && w.type !== "org.kde.plasma.taskmanager") {
            continue;
        }
        w.currentConfigGroup = ["General"];
        var launchers = asList(w.readConfig("launchers", ""));
        var at = launchers.indexOf(CC);
        if (at < 0 || launchers.indexOf(BOOST) >= 0) {
            continue;
        }
        launchers.splice(at + 1, 0, BOOST);
        w.writeConfig("launchers", launchers.join(","));
        w.reloadConfig();
    }
}
