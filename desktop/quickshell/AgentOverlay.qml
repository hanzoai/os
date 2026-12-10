// Hanzo OS — Native AI & Agent Activity Overlay (SUPER + A)
// Talks exclusively to the single local hanzod daemon (http://127.0.0.1:3690).
// Zero Electron, zero duplicate Node daemon.
// License: MIT OR Apache-2.0
import QtQuick
import QtQuick.Layouts
import Quickshell

PanelWindow {
    id: agentOverlay

    property bool open: false
    property string hanzodUrl: "http://127.0.0.1:3695"
    property bool online: false
    property string activeModel: "unknown"
    property string entitlementTier: "free"
    property var agents: []
    property string promptText: ""
    property string responseText: ""
    property bool busy: false

    visible: open
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    focusable: true

    anchors {
        top: true
        bottom: true
        right: true
    }
    implicitWidth: 440

    function refreshStatus() {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", hanzodUrl + "/v1/ai/status");
        xhr.timeout = 2000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status >= 200 && xhr.status < 300) {
                try {
                    const data = JSON.parse(xhr.responseText);
                    agentOverlay.online = (data.status === "ok" || data.healthy === true);
                    agentOverlay.activeModel = (data.inference_ready && data.active_model) ? data.active_model : "no-model";
                    agentOverlay.entitlementTier = data.entitlement_tier || "free";
                    agentOverlay.agents = data.agents || [];
                } catch (e) {
                    agentOverlay.online = true;
                }
            } else {
                agentOverlay.online = false;
                agentOverlay.activeModel = "offline";
                agentOverlay.agents = [];
            }
        };
        xhr.onerror = function() {
            agentOverlay.online = false;
            agentOverlay.activeModel = "offline";
            agentOverlay.agents = [];
        };
        xhr.send();
    }

    function sendPrompt() {
        const msg = promptText.trim();
        if (msg.length === 0 || busy) return;
        busy = true;
        responseText = "Querying hanzod...";
        const xhr = new XMLHttpRequest();
        xhr.open("POST", hanzodUrl + "/v1/chat/completions");
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.timeout = 30000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            agentOverlay.busy = false;
            if (xhr.status >= 200 && xhr.status < 300) {
                try {
                    const res = JSON.parse(xhr.responseText);
                    const choice = (res.choices && res.choices.length > 0) ? res.choices[0] : null;
                    agentOverlay.responseText = (choice && choice.message && choice.message.content)
                        ? choice.message.content
                        : xhr.responseText;
                } catch (e) {
                    agentOverlay.responseText = xhr.responseText;
                }
            } else {
                agentOverlay.responseText = "hanzod returned HTTP " + xhr.status + " — check `systemctl --user status hanzod.service`";
            }
        };
        xhr.onerror = function() {
            agentOverlay.busy = false;
            agentOverlay.responseText = "Unable to reach hanzod at " + hanzodUrl;
        };
        xhr.send(JSON.stringify({
            model: agentOverlay.activeModel,
            messages: [{ role: "user", content: msg }]
        }));
        promptText = "";
    }

    onOpenChanged: {
        if (open) {
            refreshStatus();
            promptInput.forceActiveFocus();
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.topMargin: Theme.barHeight + 8
        anchors.bottomMargin: 8
        anchors.rightMargin: 8
        radius: Theme.radius + 2
        color: Theme.surface
        border.color: Theme.borderActive
        border.width: Theme.borderWidth

        Keys.onEscapePressed: agentOverlay.open = false

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    width: 8
                    height: 8
                    radius: 4
                    color: agentOverlay.online ? Theme.success : Theme.warning
                }

                Text {
                    text: "HANZO AGENT"
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.bold: true
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: agentOverlay.entitlementTier.toUpperCase()
                    color: Theme.fgSubtle
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            // Runtime card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 54
                radius: Theme.radius
                color: Theme.bg
                border.color: Theme.border
                border.width: Theme.borderWidth

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 2

                    Text {
                        text: "Runtime: " + (agentOverlay.online ? "hanzod @ 127.0.0.1:3690" : "hanzod offline")
                        color: Theme.fg
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                    Text {
                        text: "Model: " + agentOverlay.activeModel + "  |  Active agents: " + agentOverlay.agents.length
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }
            }

            // Response / activity output
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radius
                color: Theme.bg
                border.color: Theme.border
                border.width: Theme.borderWidth

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 10
                    contentHeight: responseLabel.implicitHeight
                    clip: true

                    Text {
                        id: responseLabel
                        width: parent.width
                        wrapMode: Text.Wrap
                        color: Theme.fg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        text: agentOverlay.responseText.length > 0
                              ? agentOverlay.responseText
                              : "Ready. Ask local hanzod inference or inspect active agents.\nPaid models and apps remain gated by Hanzo IAM + Entitlements."
                    }
                }
            }

            // Prompt bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 38
                radius: Theme.radius
                color: Theme.bg
                border.color: promptInput.activeFocus ? Theme.borderActive : Theme.border
                border.width: Theme.borderWidth

                TextInput {
                    id: promptInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    text: agentOverlay.promptText
                    onTextChanged: agentOverlay.promptText = text
                    Keys.onReturnPressed: agentOverlay.sendPrompt()
                    Keys.onEscapePressed: agentOverlay.open = false
                }
            }
        }
    }
}
