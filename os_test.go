// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func check(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func read(t *testing.T, file string) string {
	t.Helper()
	b, err := os.ReadFile(file)
	check(t, err)
	return string(b)
}

func decode(t *testing.T, file string, dest any) {
	t.Helper()
	if err := json.Unmarshal([]byte(read(t, file)), dest); err != nil {
		t.Fatalf("%s: %v", file, err)
	}
}

func contains(t *testing.T, label, text string, tokens ...string) {
	t.Helper()
	for _, token := range tokens {
		if !strings.Contains(text, token) {
			t.Errorf("%s missing %q", label, token)
		}
	}
}

func requireFile(t *testing.T, file string, tokens ...string) {
	t.Helper()
	contains(t, file, read(t, file), tokens...)
}

func reject(t *testing.T, file, text string, tokens ...string) {
	t.Helper()
	for _, token := range tokens {
		if strings.Contains(text, token) {
			t.Errorf("%s still uses %q", file, token)
		}
	}
}

func matches(t *testing.T, file, text string, pattern string) {
	t.Helper()
	if !regexp.MustCompile(pattern).MatchString(text) {
		t.Errorf("%s: missing pattern %s", file, pattern)
	}
}

func run(t *testing.T, name string, args ...string) string {
	t.Helper()
	cmd := exec.CommandContext(t.Context(), name, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("%s %v: %v\n%s", name, args, err, out)
	}
	return string(out)
}

func installed(name string) bool {
	_, err := exec.LookPath(name)
	return err == nil
}

func isolated(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	for _, key := range []string{"HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_RUNTIME_DIR"} {
		dir := filepath.Join(root, key)
		check(t, os.Mkdir(dir, 0700))
		t.Setenv(key, dir)
	}
	return root
}
