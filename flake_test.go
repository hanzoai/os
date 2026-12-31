// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func nix(t *testing.T, sub string, args ...string) string {
	t.Helper()
	return run(t, "nix", append([]string{"--extra-experimental-features", "nix-command flakes", sub}, append(args, "--no-write-lock-file")...)...)
}

func TestFlake(t *testing.T) {
	if !installed("nix") {
		t.Skip("the current guest lacks Nix")
	}
	// Evaluate each family together so hosts share an evaluation.
	for name, fields := range map[string][]string{
		"nixosConfigurations": {
			"hanzo-os.config.networking.hostName",
			"hanzo-os.config.system.nixos.distroName",
			"hanzo-os.config.system.nixos.distroId",
			"evo.config.networking.hostName",
			"evo.config.hanzo.os.kube.enable",
			"evo.config.hanzo.os.apps99.enable",
			"evo.config.hanzo.os.gnome.enable",
			"evo.config.hanzo.tuning.enable",
			"evo.config.hanzo.tuning.winOndemand.enable",
			"hanzo-os-van.config.hanzo.tuning.enable",
			"hanzo-os-aarch64.config.networking.hostName",
			"hanzo-os-headless.config.networking.hostName",
			"hanzo-os-headless-aarch64.config.networking.hostName",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.ociMirrorEndpoint",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.quasarZapEndpoint",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.caCertFile",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.caBundleFile",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.perfIo.enable",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.vfs.endpoint",
			"hanzo-os-cluster-vm-x86_64.config.hanzo.vfs.caCert",
			"hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.ociMirrorEndpoint",
			"hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.quasarZapEndpoint",
			"hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.caCertFile",
			"hanzo-os-cluster-vm-aarch64.config.hanzo.perfIo.enable",
			"hanzo-os-cluster-vm-aarch64.config.hanzo.vfs.endpoint",
			"hanzo-os-iso-x86_64.config.isoImage.isoBaseName",
			"hanzo-os-iso-aarch64.config.isoImage.isoBaseName",
		},
		"homeConfigurations": {
			"hanzo.config.hanzo.desktop.theme",
			"hanzo-aarch64.config.hanzo.desktop.theme",
			"hanzo-linux.config.hanzo.desktop.preserveHostGpuDrivers",
			"hanzo-linux-aarch64.config.hanzo.desktop.preserveHostGpuDrivers",
			"hanzo-linux-rocm.config.hanzo.desktop.accelerator",
			"hanzo-linux-cuda.config.hanzo.desktop.accelerator",
			"hanzo-linux-cuda-aarch64.config.hanzo.desktop.accelerator",
			"hanzo-dgx.config.hanzo.desktop.preserveHostGpuDrivers",
		},
		"darwinConfigurations": {
			"hanzo-mac-arm64.config.hanzo.darwin.enable",
			"hanzo-mac-x86_64.config.hanzo.darwin.enable",
		},
		"packages": {
			"x86_64-linux.hanzo-os.name",
			"aarch64-linux.hanzo-os.name",
			"x86_64-linux.exec.name",
			"aarch64-linux.exec.name",
		},
	} {
		eval := "cfg: [ cfg." + strings.Join(fields, " cfg.") + " ]"
		nix(t, "eval", "--json", "--apply", eval, ".#"+name)
	}
	const bad = `vm:
      let
        badHttp = vm.extendModules {
          modules = [{
            hanzo.clusterVm = {
              ociMirrorEndpoint = "http://oci.zt";
              iamIssuer = "http://hanzo.id";
              vmZapEndpoint = "unix:///run/containerd/containerd.sock";
              quasarZapEndpoint = "http://127.0.0.1:2379";
            };
          }];
        };
        badSvcCluster = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git-ha.hanzo.svc.cluster.local:3031";
          }];
        };
        badHanzoSvc = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git.hanzo.svc:3031";
          }];
        };
        goodGitZt = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git.zt";
          }];
        };
        badVfs = vm.extendModules {
          modules = [{
            hanzo.vfs.endpoint = "https://s3.hanzo.svc.cluster.local:18901";
            hanzo.perfIo.build.sccacheEndpoint = "http://s3.zt:18901";
          }];
        };
        failed = cfg: builtins.map (x: x.message) (builtins.filter (x: !x.assertion) cfg.config.assertions);
      in {
        http = failed badHttp;
        svcCluster = failed badSvcCluster;
        hanzoSvc = failed badHanzoSvc;
        goodGitZt = failed goodGitZt;
        badVfs = failed badVfs;
      }`
	cmd := exec.CommandContext(t.Context(), "nix", "--extra-experimental-features", "nix-command flakes", "eval", "--no-write-lock-file", "--json", "--apply", bad, ".#nixosConfigurations.hanzo-os-cluster-vm-x86_64")
	cmd.Stderr = os.Stderr
	data, err := cmd.Output()
	check(t, err)
	var failures map[string][]string
	check(t, json.Unmarshal(data, &failures))
	contains(t, "invalid profiles", strings.Join(append(failures["http"], failures["badVfs"]...), "\n"),
		"Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://",
		"Plaintext http:// IAM issuer is forbidden; use https://",
		"vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)",
		"quasarZapEndpoint must use Pure-PQ zap+pq://",
		"hanzo.vfs.endpoint must use Pure-PQ ZAP over native Hanzo ZT",
		"hanzo.perfIo.build.sccacheEndpoint must use Pure-PQ TLS 1.3 over native Hanzo ZT",
	)
	const message = "ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden"
	for _, key := range []string{"svcCluster", "hanzoSvc"} {
		if !slices.Contains(failures[key], message) {
			t.Errorf("%s allowed service DNS outside the fabric", key)
		}
	}
	if errors, ok := failures["goodGitZt"]; !ok || len(errors) > 0 {
		t.Errorf("valid mirror failed: %v", errors)
	}
	nix(t, "flake", "check", ".")
}

func TestNixLaunchers(t *testing.T) {
	if !installed("nix") {
		t.Skip("the current guest lacks Nix")
	}
	dir := nixBuild(t, "hanzo-app-launchers")
	files, err := filepath.Glob(dir + "/share/applications/hanzo-app-*.desktop")
	check(t, err)
	if len(files) != 99 {
		t.Fatalf("expected 99 launchers, got %d", len(files))
	}
	requireFile(t, dir+"/share/applications/hanzo-app-chat.desktop", "/bin/hanzo-desktop-open chat\n")
	var registry struct {
		Apps  []struct{ ID string }
		Count int
	}
	decode(t, dir+"/share/hanzo/apps-registry.json", &registry)
	if len(registry.Apps) != 99 || registry.Count != 99 {
		t.Fatal("launcher metadata does not match the catalog")
	}
}

func nixBuild(t *testing.T, name string) string {
	t.Helper()
	cmd := exec.CommandContext(t.Context(), "nix", "--extra-experimental-features", "nix-command flakes", "build", "--no-write-lock-file", "--no-link", "--print-out-paths", ".#"+name)
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	check(t, err)
	path := strings.TrimSpace(string(out))
	if !strings.HasPrefix(path, "/nix/store/") || strings.Contains(path, "\n") {
		t.Fatalf("expected one %s store path", name)
	}
	return path
}
