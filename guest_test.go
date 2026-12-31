// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Use the test binary as a recording guest process. Enrollment never leaves the VM.
func TestMain(m *testing.M) {
	if filepath.Base(os.Args[0]) == "runner" {
		fmt.Println(strings.Join(os.Args[1:], " "), "labels="+os.Getenv("RUNNER_LABELS"))
		os.Exit(0)
	}
	os.Exit(m.Run())
}

func TestGuest(t *testing.T) {
	const file = "sandbox/hanzo-runner-init.sh"
	run(t, "sh", "-n", file)
	if regexp.MustCompile(`(?m)^\s*sleep\s+[0-9"$]`).MatchString(read(t, file)) {
		t.Errorf("runner startup uses a fixed delay")
	}
	requireFile(t, "sandbox/default.nix", "rustc", "cargo", "compiler", "runnerBun", "tsgo", "python3")
	root := t.TempDir()
	self, err := os.Executable()
	check(t, err)
	check(t, os.Symlink(self, root+"/runner"))
	check(t, os.WriteFile(root+"/system", []byte("system\n"), 0600))
	check(t, os.WriteFile(root+"/pq", []byte("fabric\n"), 0600))
	guest := func(env []string, args ...string) (string, error) {
		t.Helper()
		ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, "sh", append([]string{file}, args...)...)
		cmd.Env = append([]string{"PATH=" + os.Getenv("PATH"), "TMPDIR=" + root, "HOME=" + root + "/home",
			"HANZO_WORK_DIR=" + root + "/work", "HANZO_DATA_DIR=" + root + "/data", "HANZO_RUNNER_BIN=" + root + "/runner",
			"SSL_CERT_FILE=" + root + "/system", "HANZO_PQ_CA_CERT=" + root + "/pq"}, env...)
		out, err := cmd.CombinedOutput()
		if ctx.Err() != nil {
			t.Fatal(ctx.Err())
		}
		return strings.TrimSpace(string(out)), err
	}
	ca, err := guest(nil, "printenv", "SSL_CERT_FILE")
	check(t, err)
	if read(t, ca) != "system\nfabric\n" {
		t.Fatal("unexpected guest CA bundle")
	}
	out, err := guest(nil, "broker")
	check(t, err)
	contains(t, "broker", out, "broker labels=")
	const instance = "RUNNER_INSTANCE_URL=https://factory.hanzo.ai"
	const broker = "HANZO_RUNNER_BROKER=https://broker.zt"
	out, err = guest([]string{instance, broker, "RUNNER_LABELS=linux-amd64,ubuntu-24.04:host", "RUNNER_EPHEMERAL=true"})
	check(t, err)
	contains(t, "runner", out, "register --instance https://factory.hanzo.ai", "--ephemeral", "daemon --once", "labels=linux-amd64:host,ubuntu-24.04:host")
	for _, cfg := range [][]string{
		{"RUNNER_INSTANCE_URL=http://git.zt"},
		{"HANZO_OCI_REGISTRY=https://oci.hanzo.svc"},
		{instance, broker, "RUNNER_LABELS=linux-amd64:docker://alpine"},
		{instance, broker, "HANZO_IAM_ASSERTION=/run/secrets/assertion"},
		{instance, broker, "RUNNER_REGISTRATION_TOKEN=fixture"},
	} {
		out, err := guest(cfg)
		if err == nil || strings.Contains(out, "register --instance") {
			t.Errorf("expected refusal before enrollment for %s", strings.Split(cfg[len(cfg)-1], "=")[0])
		}
	}
}
