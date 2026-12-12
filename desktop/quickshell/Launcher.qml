// Hanzo OS — Keyboard-First 99-App Launcher & Shortcuts Overlay
// Reads ~/.config/hanzo/apps-registry.json and launches apps through hanzo-desktop-open
// so IAM + Entitlement + hanzod gating is strictly preserved.
// License: MIT OR Apache-2.0
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io

PanelWindow {
    id: launcher

    property bool open: false
    property bool showShortcuts: false
    property string query: ""
    property int selectedIndex: 0
    property var allApps: []
    property var filteredApps: []
    property var shortcutCategories: []

    readonly property string configBase: {
        const cfg = Quickshell.env("XDG_CONFIG_HOME");
        return (cfg && cfg.length > 0) ? cfg : (Quickshell.env("HOME") + "/.config");
    }

    visible: open || showShortcuts
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    focusable: true

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    function openApps() {
        showShortcuts = false;
        open = true;
        query = "";
        selectedIndex = 0;
        filterApps();
        searchInput.forceActiveFocus();
    }

    function openShortcuts() {
        open = false;
        showShortcuts = true;
    }

    function closeAll() {
        open = false;
        showShortcuts = false;
    }

    function filterApps() {
        const q = query.trim().toLowerCase();
        const result = [];
        for (let i = 0; i < allApps.length; i++) {
            const app = allApps[i];
            if (q.length === 0) {
                result.push(app);
            } else {
                const hay = ((app.id || "") + " " + (app.name || "") + " " + (app.suite || "") + " " + (app.tier || "")).toLowerCase();
                if (hay.indexOf(q) !== -1) {
                    result.push(app);
                }
            }
        }
        filteredApps = result;
        if (selectedIndex >= filteredApps.length) {
            selectedIndex = Math.max(0, filteredApps.length - 1);
        }
    }

    function launchApp(app) {
        if (!app || !app.id) return;
        launchProc.command = ["hanzo-desktop-open", app.id];
        launchProc.running = true;
        closeAll();
    }

    Process {
        id: launchProc
        running: false
    }

    FileView {
        id: registryFile
        path: launcher.configBase + "/hanzo/apps-registry.json"
        watchChanges: true
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                launcher.allApps = parsed.apps || [];
                launcher.filterApps();
            } catch (e) {
                console.warn("Hanzo Launcher: invalid apps-registry.json:", e);
            }
        }
        onFileChanged: reload()
    }

    FileView {
        id: shortcutsFile
        path: launcher.configBase + "/hanzo/shortcuts.json"
        watchChanges: true
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                launcher.shortcutCategories = parsed.categories || [];
            } catch (e) {
                console.warn("Hanzo Launcher: invalid shortcuts.json:", e);
            }
        }
        onFileChanged: reload()
    }

    // Scrim backdrop
    Rectangle {
        anchors.fill: parent
        color: "#88000000"
        MouseArea {
            anchors.fill: parent
            onClicked: launcher.closeAll()
        }
    }

    // Main centered modal card
    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 660)
        height: Math.min(parent.height - 96, 520)
        radius: Theme.radius + 2
        color: Theme.surface
        border.color: Theme.borderActive
        border.width: Theme.borderWidth

        Keys.onEscapePressed: launcher.closeAll()

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            // Header bar
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: launcher.showShortcuts ? "HANZO SHORTCUTS" : "HANZO APPS"
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.bold: true
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: launcher.showShortcuts
                          ? "ESC to close"
                          : (launcher.filteredApps.length + " / " + launcher.allApps.length + " apps")
                    color: Theme.fgSubtle
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
            }

            // Search input (apps mode)
            Rectangle {
                visible: !launcher.showShortcuts
                Layout.fillWidth: true
                implicitHeight: 36
                radius: Theme.radius
                color: Theme.bg
                border.color: searchInput.activeFocus ? Theme.borderActive : Theme.border
                border.width: Theme.borderWidth

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    selectionColor: Theme.borderActive
                    selectedTextColor: Theme.bg
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                    text: launcher.query
                    onTextChanged: {
                        launcher.query = text;
                        launcher.selectedIndex = 0;
                        launcher.filterApps();
                    }
                    Keys.onDownPressed: {
                        if (launcher.selectedIndex < launcher.filteredApps.length - 1) {
                            launcher.selectedIndex += 1;
                        }
                    }
                    Keys.onUpPressed: {
                        if (launcher.selectedIndex > 0) {
                            launcher.selectedIndex -= 1;
                        }
                    }
                    Keys.onReturnPressed: {
                        if (launcher.filteredApps.length > 0) {
                            launcher.launchApp(launcher.filteredApps[launcher.selectedIndex]);
                        }
                    }
                    Keys.onEscapePressed: launcher.closeAll()
                }
            }

            // App list view
            ListView {
                visible: !launcher.showShortcuts
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 4
                model: launcher.filteredApps
                currentIndex: launcher.selectedIndex

                delegate: Rectangle {
                    required property var modelData
                    required property int index

                    width: ListView.view.width
                    height: 40
                    radius: Theme.radius
                    color: index === launcher.selectedIndex ? Theme.surfaceElevated : "transparent"
                    border.color: index === launcher.selectedIndex ? Theme.borderActive : "transparent"
                    border.width: Theme.borderWidth

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        Text {
                            text: modelData.name || modelData.id
                            color: Theme.fg
                            font.family: Theme.fontSans
                            font.pixelSize: 13
                            font.bold: index === launcher.selectedIndex
                        }

                        Text {
                            text: modelData.suite || ""
                            color: Theme.fgSubtle
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: tierLbl.implicitWidth + 10
                            implicitHeight: 20
                            radius: Theme.radius
                            color: Theme.bg
                            border.color: modelData.tier === "free" ? Theme.success : Theme.border
                            border.width: 1

                            Text {
                                id: tierLbl
                                anchors.centerIn: parent
                                text: (modelData.tier || "free").toUpperCase()
                                color: modelData.tier === "free" ? Theme.success : Theme.fgMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: launcher.selectedIndex = index
                        onClicked: launcher.launchApp(modelData)
                    }
                }
            }

            // Shortcuts help view
            ListView {
                visible: launcher.showShortcuts
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 12
                model: launcher.shortcutCategories

                delegate: ColumnLayout {
                    required property var modelData
                    width: ListView.view.width
                    spacing: 4

                    Text {
                        text: (modelData.name || "").toUpperCase()
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        font.bold: true
                    }

                    Repeater {
                        model: modelData.bindings || []
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Text {
                                text: modelData.keys || ""
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                Layout.preferredWidth: 240
                            }
                            Text {
                                text: modelData.description || ""
                                color: Theme.fgMuted
                                font.family: Theme.fontSans
                                font.pixelSize: 12
                                Layout.fillWidth: true
                            }
                        }
                    }
                }
            }
        }
    }
}
