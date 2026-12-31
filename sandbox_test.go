// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"

	"go.yaml.in/yaml/v4"
)

func TestSandboxBuild(t *testing.T) {
	var release struct {
		Version string
		Images  []struct {
			Name, Context, Dockerfile, Repo string
			Suffix                          string `yaml:"tag-suffix"`
			Platforms                       []string
			Args                            map[string]string
		}
	}
	check(t, yaml.Unmarshal([]byte(read(t, "hanzo.yml")), &release))
	if release.Version != "docker/sandbox.version:cat docker/sandbox.version" {
		t.Errorf("unexpected version source %q", release.Version)
	}
	// These are final release images, so the version file contains X.Y.Z.
	matches(t, "version", strings.TrimSpace(read(t, "docker/sandbox.version")), `^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`)
	const file = "Dockerfile.sandbox"
	stages := checkStages(t, file)
	expect := []string{"exec", "dev", "desktop", "browser", "android", "admin"}
	if len(release.Images) != len(expect) {
		t.Fatalf("got %d images, expected %d", len(release.Images), len(expect))
	}
	for i, im := range release.Images {
		suffix := expect[i]
		platforms := []string{"linux/amd64", "linux/arm64"}
		if suffix == "android" {
			platforms = platforms[:1]
		}
		if im.Name != "sandbox-"+suffix || im.Suffix != suffix || im.Repo != "oci.hanzo.ai/hanzoai/sandbox" || im.Args["STAGE"] != suffix || !stages[suffix] || im.Context != "." || im.Dockerfile != file || !slices.Equal(im.Platforms, platforms) {
			t.Errorf("unexpected %s recipe: %+v", suffix, im)
		}
	}
	if installed("hadolint") {
		run(t, "hadolint", "--failure-threshold", "error", file)
	}
}

func checkStages(t *testing.T, file string) map[string]bool {
	t.Helper()
	source := strings.ReplaceAll(read(t, file), "\\\n", " ")
	stages := map[string]bool{}
	last := ""
	for line := range strings.SplitSeq(source, "\n") {
		words := strings.Fields(line)
		if len(words) < 2 {
			continue
		}
		switch strings.ToUpper(words[0]) {
		case "FROM":
			if len(words) < 4 || !strings.EqualFold(words[len(words)-2], "as") {
				t.Fatalf("unnamed stage %s", line)
			}
			last = words[len(words)-1]
			if stages[last] {
				t.Errorf("duplicate stage %s", last)
			}
			stages[last] = true
		case "COPY", "ADD":
			from := ""
			args := words[1:]
			for len(args) > 0 && strings.HasPrefix(args[0], "--") {
				if value, ok := strings.CutPrefix(args[0], "--from="); ok {
					from = value
				}
				args = args[1:]
			}
			if from != "" {
				if !stages[from] || from == last {
					t.Errorf("invalid COPY stage %s", from)
				}
				continue
			}
			if len(args) < 2 {
				t.Fatalf("invalid source %s", line)
			}
			if strings.HasPrefix(args[0], "[") {
				check(t, json.Unmarshal([]byte(strings.Join(args, " ")), &args))
			}
			if len(args) < 2 {
				t.Fatalf("empty COPY instruction %s", line)
			}
			for _, src := range args[:len(args)-1] {
				if !filepath.IsLocal(src) {
					t.Fatalf("non-local source %q", src)
				}
				paths, err := filepath.Glob(src)
				check(t, err)
				if len(paths) == 0 {
					t.Errorf("missing image source %q", src)
				}
				for _, p := range paths {
					_, err := os.Stat(p)
					check(t, err)
				}
			}
		}
	}
	if last != "final" {
		t.Errorf("last stage %q, expected final", last)
	}
	return stages
}

func TestNativeChecks(t *testing.T) {
	noJS := regexp.MustCompile(`(?mi)(\b(?:nodejs|node|yarn|npx|npm|pnpm|corepack|vite|vitest|tsc)\b|actions/(checkout|setup-)|\b(?:python3?|bash|sh)\s+\S+\.(?:py|sh)\b)`)
	for _, file := range []string{"hanzo.yml", "Makefile", ".hanzo/workflows/os-overlay-ci.yml"} {
		s := read(t, file)
		if match := noJS.FindString(s); match != "" {
			t.Errorf("non-native build command %q in %s", match, file)
		}
	}
}
