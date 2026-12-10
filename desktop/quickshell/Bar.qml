// Hanzo OS — Native Quickshell Top Bar
// Displays Hyprland workspaces, active window, hanzod local inference status, theme & clock.
// License: MIT OR Apache-2.0
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland

PanelWindow {
    id: bar

    signal toggleLauncherRequested()
    signal toggleAgentRequested()
    signal toggleShortcutsRequested()
    signal cycleThemeRequested()

    property string hanzodUrl: "http://127.0.0.1:3695"
    property bool hanzodOnline: false
    property string activeModel: "offline"
    property int activeAgents: 0
    property string clockText: Qt.formatDateTime(new Date(), "ddd MMM dd  HH:mm")

    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: Theme.barHeight
    color: Theme.bg

    function pollHanzod() {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", hanzodUrl + "/v1/ai/status");
        xhr.timeout = 1800;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status >= 200 && xhr.status < 300) {
                try {
                    const data = JSON.parse(xhr.responseText);
                    bar.hanzodOnline = (data.status === "ok" || data.healthy === true);
                    bar.activeModel = (data.inference_ready && data.active_model) ? data.active_model : "no-model";
                    bar.activeAgents = data.active_agents || 0;
                } catch (e) {
                    bar.hanzodOnline = true;
                    bar.activeModel = "no-model";
                }
            } else {
                bar.hanzodOnline = false;
                bar.activeModel = "offline";
                bar.activeAgents = 0;
            }
        };
        xhr.onerror = function() {
            bar.hanzodOnline = false;
            bar.activeModel = "offline";
            bar.activeAgents = 0;
        };
        xhr.send();
    }

    Timer {
        interval: 3000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: bar.pollHanzod()
    }

    Timer {
        interval: 10000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: bar.clockText = Qt.formatDateTime(new Date(), "ddd MMM dd  HH:mm")
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.bg
        border.color: Theme.border
        border.width: 0

        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
            }
            height: 1
            color: Theme.border
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 10

            // Left: Hanzo launcher trigger + Hyprland workspaces
            Rectangle {
                implicitHeight: 22
                implicitWidth: brandRow.implicitWidth + 14
                radius: Theme.radius
                color: brandMouse.containsMouse ? Theme.surfaceElevated : Theme.surface
                border.color: Theme.border
                border.width: Theme.borderWidth

                RowLayout {
                    id: brandRow
                    anchors.centerIn: parent
                    spacing: 6
                    Text {
                        text: "H"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                    }
                    Text {
                        text: "APPS"
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    id: brandMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.toggleLauncherRequested()
                }
            }

            RowLayout {
                spacing: 4
                Repeater {
                    model: 9
                    delegate: Rectangle {
                        required property int index
                        readonly property int wsId: index + 1
                        readonly property bool isFocused: Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id === wsId

                        implicitWidth: 22
                        implicitHeight: 22
                        radius: Theme.radius
                        color: isFocused ? Theme.accent : Theme.surface
                        border.color: isFocused ? Theme.borderActive : Theme.border
                        border.width: Theme.borderWidth

                        Text {
                            anchors.centerIn: parent
                            text: parent.wsId
                            color: parent.isFocused ? Theme.bg : Theme.fgMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: parent.isFocused
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Hyprland.dispatch("workspace " + parent.wsId)
                        }
                    }
                }
            }

            // Center: Active window title
            Item {
                Layout.fillWidth: true
                implicitHeight: 22
                Text {
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - 16)
                    elide: Text.ElideRight
                    text: (Hyprland.activeToplevel && Hyprland.activeToplevel.title)
                          ? Hyprland.activeToplevel.title
                          : "Hanzo OS"
                    color: Theme.fgMuted
                    font.family: Theme.fontSans
                    font.pixelSize: 12
                }
            }

            // Right: hanzod local inference pill + shortcuts + theme + clock
            Rectangle {
                implicitHeight: 22
                implicitWidth: aiRow.implicitWidth + 14
                radius: Theme.radius
                color: aiMouse.containsMouse ? Theme.surfaceElevated : Theme.surface
                border.color: bar.hanzodOnline ? Theme.borderActive : Theme.border
                border.width: Theme.borderWidth

                RowLayout {
                    id: aiRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: bar.hanzodOnline ? Theme.success : Theme.warning
                    }

                    Text {
                        text: bar.hanzodOnline
                              ? ("hanzod: " + bar.activeModel + (bar.activeAgents > 0 ? " (" + bar.activeAgents + ")" : ""))
                              : "hanzod: offline"
                        color: Theme.fg
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                MouseArea {
                    id: aiMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.toggleAgentRequested()
                }
            }

            Rectangle {
                implicitHeight: 22
                implicitWidth: 24
                radius: Theme.radius
                color: helpMouse.containsMouse ? Theme.surfaceElevated : Theme.surface
                border.color: Theme.border
                border.width: Theme.borderWidth

                Text {
                    anchors.centerIn: parent
                    text: "?"
                    color: Theme.fgMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                }

                MouseArea {
                    id: helpMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.toggleShortcutsRequested()
                }
            }

            Rectangle {
                implicitHeight: 22
                implicitWidth: themeText.implicitWidth + 12
                radius: Theme.radius
                color: themeMouse.containsMouse ? Theme.surfaceElevated : Theme.surface
                border.color: Theme.border
                border.width: Theme.borderWidth

                Text {
                    id: themeText
                    anchors.centerIn: parent
                    text: Theme.name.toUpperCase()
                    color: Theme.fgMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }

                MouseArea {
                    id: themeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.cycleThemeRequested()
                }
            }

            Text {
                text: bar.clockText
                color: Theme.fg
                font.family: Theme.fontMono
                font.pixelSize: 11
            }
        }
    }
}
