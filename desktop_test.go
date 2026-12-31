// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"
)

func TestDesktopCatalog(t *testing.T) {
	root := isolated(t)
	var shortcuts struct {
		Categories []struct{ Bindings []struct{ Keys string } }
	}
	decode(t, "desktop/shortcuts/shortcuts.json", &shortcuts)
	if len(shortcuts.Categories) < 4 {
		t.Fatal("missing shortcut categories")
	}
	keys := map[string]bool{}
	for _, group := range shortcuts.Categories {
		for _, b := range group.Bindings {
			keys[b.Keys] = true
		}
	}
	for _, key := range []string{"SUPER + Return", "SUPER + Space", "SUPER + A", "SUPER + 1..9"} {
		if !keys[key] {
			t.Errorf("missing shortcut %s", key)
		}
	}
	var schema map[string]any
	decode(t, "apps/registry/schema.json", &schema)
	if len(schema) == 0 {
		t.Fatal("empty schema")
	}
	var catalog struct {
		Apps []struct{ ID, Tier, Status string }
	}
	decode(t, "apps/registry/app-catalog.json", &catalog)
	if len(catalog.Apps) != 99 {
		t.Fatalf("got %d apps, expected 99", len(catalog.Apps))
	}
	ids := map[string]bool{}
	valid := regexp.MustCompile("^[a-z0-9][a-z0-9._-]*$")
	for _, app := range catalog.Apps {
		if !valid.MatchString(app.ID) || ids[app.ID] {
			t.Fatalf("invalid or duplicate app id %q", app.ID)
		}
		ids[app.ID] = true
		if !slices.Contains([]string{"free", "founders"}, app.Tier) || !slices.Contains([]string{"live", "beta", "in_development", "proposed"}, app.Status) {
			t.Errorf("bad catalog row %v", app)
		}
	}
	run(t, "bash", "apps/registry/generate.sh", "--desktop-dir", root+"/applications", "--registry-out", root+"/apps-registry.json")
	paths, err := filepath.Glob(root + "/applications/hanzo-app-*.desktop")
	check(t, err)
	if len(paths) != len(ids) {
		t.Fatalf("got %d launchers for %d apps", len(paths), len(ids))
	}
	for id := range ids {
		requireFile(t, root+"/applications/hanzo-app-"+id+".desktop", "Exec=hanzo-desktop-open "+id+"\n")
	}
	run(t, "bash", "apps/registry/qualify-99.sh", "--out", root+"/qualification-matrix.json")
	if read(t, root+"/qualification-matrix.json") != read(t, "apps/registry/qualification-matrix.json") {
		t.Error("bundled apps differ from the qualification matrix")
	}
}

func TestThemes(t *testing.T) {
	isolated(t)
	dir, err := filepath.Abs("desktop/themes")
	check(t, err)
	t.Setenv("HANZO_THEMES_DIR", dir)
	for _, theme := range []string{"obsidian", "vantablack", "light"} {
		var palette map[string]any
		decode(t, dir+"/"+theme+"/palette.json", &palette)
		for _, key := range []string{"name", "label", "mode", "bg", "surface", "border", "borderActive", "fg", "accent"} {
			if palette[key] == nil {
				t.Errorf("%s has no %s", theme, key)
			}
		}
	}
	run(t, "bash", "desktop/themes/hanzo-theme", "set", "obsidian")
	run(t, "bash", "desktop/themes/hanzo-theme", "cycle")
	if got := strings.TrimSpace(run(t, "bash", "desktop/themes/hanzo-theme", "current")); got != "vantablack" {
		t.Errorf("unexpected theme %q", got)
	}
	for _, f := range []string{"hypr/theme.conf", "hanzo/theme/palette.json"} {
		dest, err := os.Readlink(filepath.Join(os.Getenv("XDG_CONFIG_HOME"), f))
		check(t, err)
		contains(t, f, dest, "vantablack")
	}
}

func TestQML(t *testing.T) {
	skip := regexp.MustCompile("(?s)\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'|//[^\\n]*|/\\*.*?\\*/")
	for _, path := range []string{"desktop/quickshell/Theme.qml", "desktop/quickshell/Bar.qml", "desktop/quickshell/Launcher.qml", "desktop/quickshell/AgentOverlay.qml", "desktop/quickshell/shell.qml", "desktop/themes/obsidian/Theme.qml", "desktop/themes/vantablack/Theme.qml", "desktop/themes/light/Theme.qml"} {
		t.Run(path, func(t *testing.T) {
			qml := read(t, path)
			contains(t, path, qml, "import QtQuick")
			code := skip.ReplaceAllString(qml, "")
			reject(t, path, strings.ToLower(code), "electron")
			var stack []rune
			for _, r := range code {
				if i := strings.IndexRune("({[", r); i >= 0 {
					stack = append(stack, rune(")}]"[i]))
				}
				if strings.ContainsRune(")}]", r) {
					if len(stack) == 0 || stack[len(stack)-1] != r {
						t.Fatalf("unexpected %c", r)
					}
					stack = stack[:len(stack)-1]
				}
			}
			if len(stack) != 0 {
				t.Errorf("missing delimiters %q", string(stack))
			}
			if installed("qmllint") {
				if output, err := exec.CommandContext(t.Context(), "qmllint", path).CombinedOutput(); err != nil {
					t.Logf("qmllint: %s", output)
				}
			}
		})
	}
	requireFile(t, "desktop/quickshell/Bar.qml", "http://127.0.0.1:3695", "/v1/ai/status")
	requireFile(t, "desktop/quickshell/Launcher.qml", "apps-registry.json", "hanzo-desktop-open")
}
