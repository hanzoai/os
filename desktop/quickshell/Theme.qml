// Hanzo OS — Dynamic Quickshell Theme Tokens
// Loads ~/.config/hanzo/theme/palette.json (managed by hanzo-theme) with Obsidian defaults.
// License: MIT OR Apache-2.0
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: theme

    property string name: "obsidian"
    property string label: "Hanzo Obsidian"
    property string mode: "dark"

    property color bg: "#0A0A0B"
    property color surface: "#121215"
    property color surfaceElevated: "#1A1A1F"
    property color border: "#27272E"
    property color borderActive: "#E4E4E7"
    property color fg: "#F4F4F5"
    property color fgMuted: "#A1A1AA"
    property color fgSubtle: "#71717A"
    property color accent: "#FFFFFF"
    property color accentMuted: "#D4D4D8"
    property color success: "#4ADE80"
    property color warning: "#FACC15"
    property color danger: "#F87171"

    property int radius: 6
    property int borderWidth: 1
    property string fontSans: "Inter"
    property string fontMono: "JetBrains Mono"
    property int barHeight: 32

    readonly property string palettePath: {
        const cfg = Quickshell.env("XDG_CONFIG_HOME");
        const base = (cfg && cfg.length > 0) ? cfg : (Quickshell.env("HOME") + "/.config");
        return base + "/hanzo/theme/palette.json";
    }

    function applyPaletteJson(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const p = JSON.parse(raw);
            if (p.name) theme.name = p.name;
            if (p.label) theme.label = p.label;
            if (p.mode) theme.mode = p.mode;
            if (p.bg) theme.bg = p.bg;
            if (p.surface) theme.surface = p.surface;
            if (p.surfaceElevated) theme.surfaceElevated = p.surfaceElevated;
            if (p.border) theme.border = p.border;
            if (p.borderActive) theme.borderActive = p.borderActive;
            if (p.fg) theme.fg = p.fg;
            if (p.fgMuted) theme.fgMuted = p.fgMuted;
            if (p.fgSubtle) theme.fgSubtle = p.fgSubtle;
            if (p.accent) theme.accent = p.accent;
            if (p.accentMuted) theme.accentMuted = p.accentMuted;
            if (p.success) theme.success = p.success;
            if (p.warning) theme.warning = p.warning;
            if (p.danger) theme.danger = p.danger;
            if (p.radius !== undefined) theme.radius = p.radius;
            if (p.borderWidth !== undefined) theme.borderWidth = p.borderWidth;
        } catch (err) {
            console.warn("Hanzo Theme: failed to parse palette.json:", err);
        }
    }

    function reload() {
        paletteFile.reload();
    }

    property FileView paletteFile: FileView {
        path: theme.palettePath
        watchChanges: true
        onLoaded: theme.applyPaletteJson(text())
        onFileChanged: reload()
    }
}
