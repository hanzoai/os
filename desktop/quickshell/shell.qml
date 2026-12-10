// Hanzo OS — Quickshell Root Entrypoint
// Wires Top Bar, 99-App Launcher, Shortcuts Overlay, Agent Overlay, and Hyprland IPC triggers.
// License: MIT OR Apache-2.0
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    id: root

    readonly property string cacheBase: {
        const c = Quickshell.env("XDG_CACHE_HOME");
        return (c && c.length > 0) ? c : (Quickshell.env("HOME") + "/.cache");
    }

    property string lastHandledCmd: ""

    function handleCommand(raw) {
        const line = (raw || "").trim();
        if (line.length === 0 || line === lastHandledCmd) return;
        lastHandledCmd = line;

        if (line.startsWith("toggle-launcher")) {
            if (launcher.open) {
                launcher.closeAll();
            } else {
                agentOverlay.open = false;
                launcher.openApps();
            }
        } else if (line.startsWith("toggle-agent")) {
            if (agentOverlay.open) {
                agentOverlay.open = false;
            } else {
                launcher.closeAll();
                agentOverlay.open = true;
            }
        } else if (line.startsWith("toggle-shortcuts")) {
            if (launcher.showShortcuts) {
                launcher.closeAll();
            } else {
                agentOverlay.open = false;
                launcher.openShortcuts();
            }
        } else if (line.startsWith("reload-theme")) {
            Theme.reload();
        }
    }

    FileView {
        id: cmdFile
        path: root.cacheBase + "/hanzo/shell-cmd"
        watchChanges: true
        onLoaded: root.handleCommand(text())
        onFileChanged: reload()
    }

    Process {
        id: themeCycleProc
        command: ["hanzo-theme", "cycle"]
        running: false
    }

    Bar {
        id: topBar
        onToggleLauncherRequested: {
            if (launcher.open) {
                launcher.closeAll();
            } else {
                agentOverlay.open = false;
                launcher.openApps();
            }
        }
        onToggleAgentRequested: {
            if (agentOverlay.open) {
                agentOverlay.open = false;
            } else {
                launcher.closeAll();
                agentOverlay.open = true;
            }
        }
        onToggleShortcutsRequested: {
            if (launcher.showShortcuts) {
                launcher.closeAll();
            } else {
                agentOverlay.open = false;
                launcher.openShortcuts();
            }
        }
        onCycleThemeRequested: {
            themeCycleProc.running = true;
        }
    }

    Launcher {
        id: launcher
    }

    AgentOverlay {
        id: agentOverlay
    }
}
