// Bass desktop layout (runs once, on a new user's first Plasma start).
//
//  * Main panel on the primary screen (screen 0): app launcher, pinned apps
//    (with the Bass Boost on/off button after the Control Center), open
//    windows, system tray, clock.
//  * Slim panel on the second screen, if there is one: task manager that shows
//    only that screen's windows.
//  * Bass wallpaper on every desktop.

var pinned = [
    "applications:steam.desktop",
    "applications:app.zen_browser.zen.desktop",
    "applications:vesktop.desktop",
    "applications:org.kde.dolphin.desktop",
    "applications:org.bass.controlcenter.desktop",
    "applications:org.bass.boost-toggle.desktop",   // Bass Boost on/off (bass-cli)
    "applications:org.kde.konsole.desktop",
    "applications:grimoire.desktop"
];

var unit = (typeof gridUnit !== "undefined") ? gridUnit : 18;

function addTasks(panel, launchers, onlyThisScreen) {
    var tasks = panel.addWidget("org.kde.plasma.icontasks");
    tasks.currentConfigGroup = ["General"];
    if (launchers.length > 0) {
        tasks.writeConfig("launchers", launchers.join(","));
    }
    tasks.writeConfig("showOnlyCurrentScreen", onlyThisScreen);
    return tasks;
}

// Main panel. NOTE: screen 0 is assumed to be the primary screen (the 21:9 DP
// monitor). Verify this in the release checks.
var main = new Panel();
main.location = "bottom";
main.screen = 0;
main.height = Math.round(unit * 2.5);
main.hiding = "none";

var launcher = main.addWidget("org.kde.plasma.kickoff");
launcher.currentConfigGroup = ["General"];
launcher.writeConfig("icon", "bass");

addTasks(main, pinned, false);
main.addWidget("org.kde.plasma.systemtray");
main.addWidget("org.kde.plasma.digitalclock");

// Slim panel on the second screen
if (typeof screenCount !== "undefined" && screenCount > 1) {
    var slim = new Panel();
    slim.location = "bottom";
    slim.screen = 1;
    slim.height = Math.round(unit * 1.8);
    slim.hiding = "none";
    addTasks(slim, [], true);
}

// Wallpaper
var desks = desktops();
for (var i = 0; i < desks.length; i++) {
    var d = desks[i];
    d.wallpaperPlugin = "org.kde.image";
    d.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    d.writeConfig("Image", "file:///usr/share/wallpapers/Bass");
}
