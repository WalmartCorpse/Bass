/* Bass installer slideshow (shown while Calamares installs). Text only. */
import QtQuick 2.15;
import calamares.slideshow 1.0;

Presentation
{
    id: presentation

    Timer {
        interval: 20000
        running: presentation.activatedInCalamares
        repeat: true
        onTriggered: presentation.goToNextSlide()
    }

    function onActivate() { }
    function onLeave() { }

    Slide {
        Rectangle { anchors.fill: parent; color: "#0B0B12" }
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            color: "white"
            font.pixelSize: 26
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            text: "Installing Bass 1.5.<br/><br/>Everything you tried in the live session is being copied to your drive. This takes a few minutes."
        }
    }
    Slide {
        Rectangle { anchors.fill: parent; color: "#0B0B12" }
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            color: "white"
            font.pixelSize: 26
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            text: "Undo button: a snapshot is taken before and after every update. Pick an older one from the boot menu if an update breaks something."
        }
    }
    Slide {
        Rectangle { anchors.fill: parent; color: "#0B0B12" }
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            color: "white"
            font.pixelSize: 26
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            text: "Keep this USB stick: boot it and run <b>bass rescue</b> in a terminal to repair the installed system."
        }
    }
}
