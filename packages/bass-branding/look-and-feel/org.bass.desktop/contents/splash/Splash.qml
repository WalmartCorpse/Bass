/*
    Bass splash: shown by ksplashqml while Plasma starts.

    The same picture as the boot screen (plymouth/bass/bass.script): the Bass mark in
    the middle and the meter row under it, a wave running through it left to right,
    with the same sizes, colours and meter ballistics, so boot -> login -> desktop is
    one look. Images come from scripts/make-splash.py.

    ksplashqml sets `stage` as Plasma starts (Plasma 6.8 steps it 1..5 every 200 ms and
    quits at 6 or as soon as Plasma is ready; earlier 6.x moved it as each part
    loaded). Here: the art fades in at once, and at stage 5 (or at 1.6 s, so the splash
    is gone within 2 s) the whole splash fades out to the desktop behind it.
    Only QtQuick is used, so it also loads outside Plasma (tests, previews).
*/

import QtQuick

Item {
    id: root

    property int stage
    // previews and tests: >= 0 shows the picture at that many seconds, no animation
    property real previewTime: -1

    readonly property real s: Math.min(height / 1080, width / 1920)
    function px(v) { return Math.round(v * s) }

    // geometry at 1080 lines, as in make-splash.py and bass.script
    readonly property int bars: 31
    readonly property int segs: 16
    readonly property int barW: px(8)
    readonly property int barH: px(110)
    readonly property int segH: px(5)
    readonly property int meterW: px(30 * 14) + barW
    readonly property int meterBottom: Math.round(height / 2) + px(216 / 2 + 64) + barH
    function segBottom(k) { return px(k * 7) }

    // meter state, stepped 50 times a second like Plymouth's refresh
    property var level: []
    property var peak: []
    property var hold: []
    property int frame: 0
    property real energy: 0
    property int tick: 0

    function wave(i, t) {
        const x = i / (bars - 1);
        const tau = 2 * Math.PI;
        const w1 = 0.5 + 0.5 * Math.sin(tau * (0.23 * t - 0.85 * x));
        const w2 = 0.5 + 0.5 * Math.sin(tau * (0.61 * t - 1.9 * x) + 1.3);
        const w3 = 0.5 + 0.5 * Math.sin(tau * (1.37 * t - 3.7 * x) + 0.4);
        const arch = 0.78 + 0.22 * Math.sin(Math.PI * x);
        return Math.max(0, Math.min(1, (0.10 + 0.52 * w1 * w1 + 0.24 * w2 + 0.12 * w3) * arch));
    }

    function step() {
        frame++;
        const t = frame / 50;
        let sum = 0;
        for (let i = 0; i < bars; i++) {
            const target = wave(i, t);
            if (target > level[i])
                level[i] += (target - level[i]) * 0.45;
            else
                level[i] = Math.max(target, level[i] - 0.018);
            if (level[i] >= peak[i]) {
                peak[i] = level[i];
                hold[i] = 50;
            } else if (hold[i] > 0) {
                hold[i]--;
            } else {
                peak[i] = Math.max(level[i], peak[i] - 0.006);
            }
            sum += level[i];
        }
        energy = sum / bars;
    }

    function advanceTo(seconds) {
        const want = Math.floor(seconds * 50);
        if (want === frame)
            return;
        while (frame < want)
            step();
        tick++;
    }

    Component.onCompleted: {
        const z = [], p = [], h = [];
        for (let i = 0; i < bars; i++) { z.push(0); p.push(0); h.push(0); }
        level = z; peak = p; hold = h;
        if (previewTime >= 0)
            advanceTo(previewTime);
    }
    onPreviewTimeChanged: if (previewTime >= 0) advanceTo(previewTime)

    FrameAnimation {
        running: root.previewTime < 0
        onTriggered: root.advanceTo(elapsedTime)
    }

    // fade out: at stage 5, or at 1.6 s at the latest
    property bool leaving: stage >= 5 || lateTimer.fired || (previewTime >= 1.6)
    Timer {
        id: lateTimer
        property bool fired: false
        interval: 1600
        running: root.previewTime < 0
        onTriggered: fired = true
    }
    opacity: leaving ? (previewTime >= 0 ? 0.5 : 0) : 1   // a preview shows it half way
    Behavior on opacity {
        enabled: root.previewTime < 0
        NumberAnimation { duration: 250; easing.type: Easing.InOutQuad }
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: "#0b0d14" }
            GradientStop { position: 1; color: "#120f21" }
        }
    }

    Item {
        id: art
        anchors.fill: parent
        // fade in like the boot screen (0.7 s there; quicker here, the splash is short)
        opacity: root.previewTime >= 0 ? Math.min(1, root.previewTime / 0.25) : shown
        property real shown: 0
        NumberAnimation on shown { from: 0; to: 1; duration: 250; running: root.previewTime < 0 }

        Image {
            source: "images/glow.png"
            width: root.px(640); height: width
            anchors.centerIn: parent
            smooth: true
            opacity: 0.55 + 0.45 * root.energy
        }
        Image {
            source: "images/logo.png"
            width: root.px(216); height: width
            anchors.centerIn: parent
            smooth: true
            opacity: 0.88 + 0.12 * root.energy
        }

        Repeater {
            model: root.bars
            Item {
                id: column
                required property int index
                x: Math.floor(root.width / 2 - root.meterW / 2) + root.px(index * 14)
                y: root.meterBottom - root.barH
                width: root.barW
                height: root.barH

                readonly property real v: (root.tick, root.level[index] * root.segs)
                readonly property int k: Math.min(Math.floor(v), root.segs)
                readonly property int p: (root.tick, Math.min(Math.floor(root.peak[index] * root.segs), root.segs - 1))

                // unlit segments
                Image {
                    source: "images/bar.png"
                    anchors.fill: parent
                    opacity: 0.07
                }
                // lit segments: the bottom k of the column
                Item {
                    clip: true
                    width: parent.width
                    height: column.k > 0 ? root.segBottom(column.k - 1) + root.segH : 0
                    anchors.bottom: parent.bottom
                    Image {
                        source: "images/bar.png"
                        width: root.barW; height: root.barH
                        anchors.bottom: parent.bottom
                    }
                }
                // the segment above them fades in as the level gets there
                Segment { seg: column.k; opacity: column.k < root.segs ? column.v - column.k : 0 }
                // peak hold
                Segment { seg: column.p; opacity: column.p > column.k ? 0.9 : 0 }
            }
        }
    }

    component Segment: Item {
        property int seg
        clip: true
        width: root.barW
        height: root.segH
        y: root.barH - root.segBottom(seg) - root.segH
        Image {
            source: "images/bar.png"
            width: root.barW; height: root.barH
            y: -parent.y
        }
    }
}
