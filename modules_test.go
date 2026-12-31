// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestModules(t *testing.T) {
	var lock struct {
		Nodes map[string]struct{ Original struct{ Ref string } }
	}
	decode(t, "flake.lock", &lock)
	release := lock.Nodes["home-manager"].Original.Ref
	if release != "release-25.05" {
		t.Fatalf("unexpected Home Manager release %q", release)
	}
	installer := read(t, "installers/linux/install.sh")
	contains(t, "Linux installer", installer, "HOME_MANAGER_RELEASE=\""+release+"\"")
	reject(t, "Linux installer", installer, "release-24.05")
	for path, required := range map[string][]string{
		"node/host-hygiene.nix": {
			"default = \"200M\"",
			"default = \"64M\"",
			"RuntimeMaxUse=",
			"default = \"7day\"",
			"default = \"30s\"",
			"default = 1000",
			"10-hanzo-noise-filter.conf",
			"hanzo-disk-gc",
			"hanzo-rust-autoclean",
		},
		"node/mem-io-tuning.nix": {
			"options.hanzo.tuning",
			"\"vm.swappiness\"",
			"\"vm.vfs_cache_pressure\"",
			"\"vm.dirty_background_ratio\"",
			"\"vm.dirty_ratio\"",
			"\"vm.watermark_scale_factor\"",
			"\"vm.page-cluster\"",
			"\"vm.max_map_count\"",
			"\"fs.file-max\"",
			"\"fs.inotify.max_user_watches\"",
			"\"fs.inotify.max_user_instances\"",
			"\"net.core.rmem_max\"",
			"\"net.core.wmem_max\"",
			"\"net.ipv4.tcp_keepalive_time\"",
			"DefaultLimitNOFILE=",
			"default = 2097152;",
			"forbidOutOfBandLlmDaemons",
			"ManagedOOMPreference = \"avoid\";",
			"ManagedOOMMemoryPressure = \"kill\";",
			"fileSystems.\"/dev/shm\"",
			"r8127DisableEee",
			"transparent_hugepage=",
			"/sys/kernel/mm/transparent_hugepage/enabled",
			"/sys/kernel/mm/transparent_hugepage/defrag",
			"/sys/kernel/mm/lru_gen/enabled",
			"if pkgs.stdenv.hostPlatform.isAarch64 then 3 else 7",
			"zramSwap",
			"algorithm = lib.mkDefault \"zstd\"",
			"zswap.compressor=zstd",
			"/sys/kernel/mm/ksm/run",
			"services.earlyoom",
			"cloud-hypervisor",
			"virtiofsd",
			"KERNEL==\"nvme[0-9]*n[0-9]*\"",
			"ATTR{queue/scheduler}=\"none\"",
			"ATTR{queue/read_ahead_kb}=",
			"services.postfix.enable",
			"virtualisation.libvirtd.enable",
			"systemd.slices.build",
			"default = \"400%\"",
			"default = \"8G\"",
			"default = \"12G\"",
			"default = \"2G\"",
			"hanzo-build",
			"hanzo-win-ondemand",
			"systemd.sockets.hanzo-win-ondemand",
			"systemd.slices.hanzo-vm",
		},
		"modules/common/default.nix": {
			"../../node/host-hygiene.nix",
			"../../node/mem-io-tuning.nix",
			"hanzo.tuning.enable = lib.mkDefault true;",
			"hanzo.hostHygiene",
			"systemMaxUse = lib.mkDefault \"200M\";",
			"runtimeMaxUse = lib.mkDefault \"64M\";",
		},
		"node/accelerators.nix": {
			"\"nvidia-gb10-cuda\"",
			"\"amd-strix-halo-rocm\"",
			"\"apple-silicon-metal\"",
			"\"cpu-only\"",
		},
		"node/native-services.nix": {
			"MemoryHigh",
			"MemoryMax",
			"CPUQuota",
			"IOWeight",
			"HANZO_LOCAL_FIRST",
			"hanzo-hanzod",
			"hanzo-enso",
			"hanzo-kai",
			"hanzo-zen",
			"HANZO_HA_ADAPTER = \"zap-only\";",
		},
		"modules/system/hanzo-os.nix": {
			"distroName = lib.mkDefault \"Hanzo OS\";",
			"distroId = lib.mkDefault \"hanzo\";",
			"vendorName = lib.mkDefault \"Hanzo AI\";",
			"vendorId = lib.mkDefault \"hanzo\";",
			"VERSION_CODENAME = lib.mkDefault \"sovereign\";",
			"linuxCompat.enable = lib.mkOption",
			"configDir = lib.mkOption",
			"default = \"/etc/hanzo/kube\"",
			"default = \"/var/lib/hanzo/kube\"",
			"default = \"https://hanzo.id\"",
			"default = \"hanzo-kube\"",
			"default = \"400%\"",
			"write-kubeconfig:",
			"write-kubeconfig-mode: \"0600\"",
			"- traefik",
			"- servicelb",
			"oidc-issuer-url=",
			"oidc-client-id=",
			"systemd.services.hanzo-kube",
			"apps99 = {",
			"default = \"https://oci.zt\";",
		},
		"modules/system/iso.nix": {
			"distroName = lib.mkForce \"Hanzo OS\";",
			"distroId = lib.mkForce \"hanzo\";",
			"vendorName = lib.mkForce \"Hanzo AI\";",
			"vendorId = lib.mkForce \"hanzo\";",
			"isoImage.isoBaseName = lib.mkForce \"hanzo-os\";",
			"install-hanzo-os.sh",
		},
		"apps/packages/default.nix": {
			"switch)",
			"install)",
			"rollback)",
			"hanzo-linux-compat = compat.hanzoLinuxCompat;",
		},
		"hosts/evo/default.nix": {
			"apps99.enable = true",
			"gnome.enable = lib.mkDefault true",
			"profile = \"amd-strix-halo-rocm\"",
			"memoryLow = \"1G\"",
			"ksm.enable = lib.mkDefault true",
			"winOndemand.enable = lib.mkDefault true",
			"configDir = \"/etc/hanzo/kube\"",
			"dataDir = \"/var/lib/hanzo/kube\"",
			"iamIssuer = \"https://hanzo.id\"",
			"iamClientId = \"hanzo-kube\"",
			"HANZO_CONFIG_DIR = \"/etc/hanzo\"",
			"KUBECONFIG = \"/etc/hanzo/kube/kubeconfig.yaml\"",
		},
		"hosts/van/default.nix": {
			"services.xserver.desktopManager.gnome.enable = lib.mkForce false;",
			"- \"https://oci.zt\"",
		},
		"node/si-at-home.nix": {
			"options.hanzo.siAtHome",
			"\"https://api.hanzo.ai\"",
			"settlementContract",
			"\"0xc591B82e48bFeCC1c649925FCD11ae90018fd66F\"",
			"evoEpochRegistry",
			"\"0xb5A54Dd0488906Ea8214822d2110d29bB3a348Ac\"",
			"--settlement-contract",
			"--evo-registry",
			"^0x[0-9a-fA-F]{40}$",
			"walletAddressFile",
			"LoadCredential",
			"builtins.storeDir",
			"\"127.0.0.1:36900\"",
			"\"inference\"",
			"\"rlvr-rollout\"",
			"\"blind-eval\"",
			"\"zen7-nano\"",
			"\"zen7-mini\"",
			"\"zen7-35b-a3b\"",
			"onlyWhenOnAC",
			"pauseOnGameProcess",
			"powerLimitWatts",
			"systemd.services.hanzo-si-at-home",
			"KillSignal = \"SIGTERM\"",
			"ConditionACPower",
		},
		"node/hw-bc250.nix": {
			"\"amdgpu.sg_display=0\"",
			"hardware.graphics.enable = true;",
			"zramSwap.enable = lib.mkDefault false;",
			"profile = lib.mkDefault \"bc250\";",
			"modelTier = lib.mkDefault \"zen7-mini\";",
		},
		"node/hw-rog-ally-x.nix": {
			"useOSProber = lib.mkDefault true;",
			"enable = true;",
			"profile = lib.mkDefault \"rog-ally-x\";",
			"modelTier = lib.mkDefault \"zen7-mini\";",
			"onlyWhenOnAC = lib.mkDefault true;",
		},
		"node/hw-gaming-pc.nix": {
			"useOSProber = lib.mkDefault true;",
			"profile = lib.mkDefault \"gaming-pc\";",
			"modelTier = lib.mkDefault \"auto\";",
			"pauseOnGameProcess = lib.mkDefault true;",
		},
		"sandbox/default.nix": {
			"\"oci.hanzo.ai/hanzoai/runner\"",
			"hanzo-os-runner = images.runner;",
			"/bin/hanzo-runner-init",
			"https://oci.zt",
			"etc/hanzo/registries.yaml",
			"HANZO_PQ_CA_CERT=/etc/hanzo/pq-zap-tls/ca.crt",
			"SSL_CERT_DIR=/etc/ssl/certs:/etc/hanzo/pq-zap-tls",
			"kubectl",
			"skopeo",
			"import ./tools.nix",
			"GOCACHEPROG=/bin/gocache local",
		},
		"sandbox/hanzo-runner-init.sh": {
			"zap+unix:///run/hanzo-broker/broker.sock",
			"/etc/hanzo/pq-zap-tls/ca.crt",
			"https://oci.zt",
			":host",
			"exec sleep infinity",
		},
		"flake.nix": {
			"siAtHome = ./node/si-at-home.nix;",
			"bc250 = ./node/hw-bc250.nix;",
			"rogAllyX = ./node/hw-rog-ally-x.nix;",
			"gamingPc = ./node/hw-gaming-pc.nix;",
			"hanzo-bc250 = mkSiAtHomeHost",
			"hanzo-rog-ally-x = mkSiAtHomeHost",
			"hanzo-gaming-pc = mkSiAtHomeHost",
			"clusterVm = import ./modules/system/cluster-vm.nix;",
			"hanzo-os-cluster-vm-x86_64 = mkSystem",
			"hanzo-os-cluster-vm-aarch64 = mkSystem",
			"hanzo-os-cluster-vm = clusterVmCfg.config.system.build.hanzoVmBundle;",
			"hanzo-linux =",
			"hanzo-linux-aarch64 =",
			"hanzo-linux-rocm =",
			"hanzo-linux-cuda =",
			"hanzo-linux-cuda-aarch64 =",
			"hanzo-dgx =",
			"hanzo-dgx-x86_64 =",
			"evo = evoSystem;",
			"hanzo-os-evo = evoSystem;",
			"memIoTuning = import ./node/mem-io-tuning.nix;",
			"runner = sandboxImages.runner;",
			"hanzo-os-runner = sandboxImages.hanzo-os-runner;",
		},
		"modules/system/cluster-vm.nix": {
			"default = \"https://oci.zt\";",
			"\"oci.hanzo.ai\"",
			"zap+unix:///run/hanzo-vm/zap.sock",
			"quasarZapEndpoint",
			"zap+pq://127.0.0.1:9182",
			"HANZO_QUASAR_ZAP_ENDPOINT",
			"9182",
			"/etc/hanzo",
			"/var/lib/hanzo/k8s",
			"hanzo/registries.yaml",
			"hanzo/config.yaml",
			"make-ext4-fs.nix",
			"HANZO_QUASAR_QUORUM",
			"Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://",
			"ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden",
			"Plaintext http:// IAM issuer is forbidden; use https://",
			"vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)",
			"quasarZapEndpoint must use Pure-PQ zap+pq://",
			"./perf-io.nix",
			"hanzo.perfIo.enable",
			"hanzo.vfs",
			"caCert = lib.mkDefault cfg.caCertFile;",
		},
		"node/grid.nix": {
			"default = \"https://oci.zt\";",
			"zap+unix:///run/hanzo-vm/zap.sock",
			"/etc/hanzo",
			"/var/lib/hanzo/k8s",
			"hanzo/registries.yaml",
			"Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://",
			"ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden",
		},
		"modules/system/perf-io.nix": {
			"KERNEL==\"nvme*n*\"",
			"KERNEL==\"vd*\"",
			"ATTR{queue/scheduler}=\"none\"",
			"ATTR{queue/nr_requests}=",
			"ATTR{queue/nomerges}=",
			"ATTR{queue/read_ahead_kb}=",
			"if cfg.profile == \"database\" then 128 else 1024",
			"\"kernel.io_uring_disabled\"",
			"\"fs.aio-max-nr\"",
			"\"fs.file-max\"",
			"\"fs.inotify.max_user_watches\"",
			"\"fs.inotify.max_user_instances\"",
			"\"noatime\" \"nodiratime\" \"lazytime\"",
			"zramSwap",
			"default = \"zstd\"",
			"default = 50;",
			"\"vm.swappiness\"",
			"\"vm.vfs_cache_pressure\"",
			"\"vm.dirty_background_ratio\"",
			"\"vm.dirty_ratio\"",
			"\"vm.dirty_expire_centisecs\"",
			"\"vm.dirty_writeback_centisecs\"",
			"\"vm.max_map_count\"",
			"transparent_hugepage=",
			"/sys/kernel/mm/lru_gen/enabled",
			"systemd.services.hanzo-mglru",
			"\"net.core.default_qdisc\"",
			"default = \"fq\"",
			"\"net.ipv4.tcp_congestion_control\"",
			"default = \"bbr\"",
			"\"net.ipv4.tcp_fastopen\"",
			"\"net.ipv4.tcp_tw_reuse\"",
			"\"net.core.somaxconn\"",
			"\"net.core.netdev_max_backlog\"",
			"\"net.core.rmem_max\"",
			"\"net.core.wmem_max\"",
			"\"net.ipv4.tcp_rmem\"",
			"\"net.ipv4.tcp_wmem\"",
			"\"net.netfilter.nf_conntrack_max\"",
			"environment.etc.\"gitconfig\"",
			"fsmonitor = true",
			"untrackedCache = true",
			"manyFiles = true",
			"commitGraph = true",
			"writeCommitGraph = true",
			"preloadIndex = true",
			"threads = 0",
			"version = 2",
			"version = HTTP/2",
			"environment.etc.\"profile.d/hanzo-build-perf.sh\"",
			"pkgs.mold",
			"pkgs.lld",
			"pkgs.sccache",
			"https://s3.zt:18901",
			"/var/cache/hanzo-vfs/sccache",
			"GOCACHE",
			"GOMODCACHE",
			"CARGO_HOME",
			"BUN_INSTALL_CACHE_DIR",
			"/run/hanzo-build",
			"fsType = \"tmpfs\"",
			"options.hanzo.vfs",
			"default = \"zap+pq://s3-ha.zt:18901\"",
			"default = \"/etc/hanzo/pki/ca.crt\"",
			"default = \"verify-full\"",
			"default = \"/var/cache/hanzo-vfs\"",
			"default = \"/var/lib/hanzo/vfs-journal\"",
			"systemd.services.hanzo-vfs",
			"exec \"$BIN\" serve",
			"--sslmode=\"${vfsCfg.sslMode}\"",
			"--ca-cert=\"${vfsCfg.caCert}\"",
		},
		"modules/home-manager/hanzo-desktop.nix": {
			"HANZO_VM_RUNTIME = \"hanzo-vm\"",
			"HANZO_VFS_PROVIDER = \"hanzoai/vfs\"",
			"HANZO_GPU_SCHEDULER = \"hanzod\"",
			"workspaceProfile",
			"\"nvidia-cuda\"",
			"\"amd-rocm\"",
			"LimitNOFILE = 2097152;",
			"ManagedOOMPreference = \"avoid\";",
		},
		"README.md": {
			"Hanzo AI, Inc.",
			"San Francisco, CA",
		},
	} {
		t.Run(path, func(t *testing.T) { requireFile(t, path, required...) })
	}
}

func TestGuestConfiguration(t *testing.T) {
	const vm = "modules/system/cluster-vm.nix"
	const perf = "modules/system/perf-io.nix"
	const native = "node/native-services.nix"
	reject(t, native, strings.ReplaceAll(read(t, native), "\x60network-online.target\x60", ""), "network-online.target", "HANZO_HA_ADAPTER = \"kine\"")
	reject(t, "evo", read(t, "hosts/evo/default.nix"), "k3sGuard")
	reject(t, vm, read(t, vm), "\n      2379\n")
	reject(t, perf, read(t, perf), "http://")
	for _, file := range []string{vm, perf} {
		s := read(t, file)
		reject(t, file, s, "insecure-skip-tls-verify", "sslmode=disable", "zap+tcp://", "/etc/rancher", "/var/lib/rancher", "X25519MLKEM768")
		if regexp.MustCompile("(?i)\\b(rancher|debian)\\b").MatchString(s) {
			t.Errorf("%s uses upstream paths", file)
		}
	}
	for _, file := range []string{vm, "node/grid.nix", "modules/system/hanzo-os.nix"} {
		reject(t, file, read(t, file), "zap+tcp://")
	}
	for _, file := range []string{"sandbox/default.nix", "sandbox/hanzo-runner-init.sh"} {
		reject(t, file, read(t, file), "http://", ".svc.cluster.local", ".hanzo.svc", "/cache/go", "pnpm", "nodejs")
	}
}

func TestDeploymentSources(t *testing.T) {
	for _, policy := range []struct {
		dirs    []string
		pattern string
	}{
		{[]string{"hosts/linux", "hosts/dgx", "installers/linux", "modules/home-manager", "modules/system", "modules/common", "node", "runtime", "desktop/session"},
			"(?i)kata-static|kata-containers|gvisor|s3-archive|zenlm\\.org|amazonaws\\.com|\\baws\\s+s3\\b|9410[0-9]|\\bMarket\\s+St\\b|services\\.(ollama|vllm)\\.enable\\s*=\\s*true|(ollama|vllm)\\s+serve"},
		{[]string{"node", "hosts/evo", "hosts/van", "modules/system"},
			"/(etc|var/lib)/rancher|https?://[^\\s\"']*\\.(svc\\.cluster\\.local|hanzo\\.svc|svc)\\b|X25519MLKEM768|\\b10\\.(0\\.0|44\\.\\d+)\\.\\d+\\b|(?i)(initialPassword|hashedPassword|password|api[_-]?key|secret[_-]?key|bearer\\s+[A-Za-z0-9._-]{16,})\\s*=\\s*\"[^\"]+\""},
	} {
		bad := regexp.MustCompile(policy.pattern)
		for _, dir := range policy.dirs {
			check(t, filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
				if err != nil {
					return err
				}
				if d.Type().IsRegular() && bad.MatchString(read(t, path)) {
					t.Errorf("%s contains a disallowed endpoint, setting or literal", path)
				}
				return nil
			}))
		}
	}
}

func TestNixSources(t *testing.T) {
	parse := installed("nix-instantiate")
	for _, file := range []string{
		"flake.nix",
		"system/configuration.nix",
		"hardware/intel/default.nix",
		"hardware/nvidia/default.nix",
		"home/home.nix",
		"hosts/generic/default.nix",
		"modules/darwin/default.nix",
		"hosts/native/default.nix",
		"hosts/evo/default.nix",
		"hosts/van/default.nix",
		"hosts/linux/default.nix",
		"hosts/linux/rocm.nix",
		"hosts/linux/cuda.nix",
		"hosts/dgx/default.nix",
		"modules/common/default.nix",
		"modules/home-manager/hanzo-desktop.nix",
		"modules/system/hanzo-os.nix",
		"modules/system/headless.nix",
		"modules/system/cluster-vm.nix",
		"modules/system/perf-io.nix",
		"modules/system/iso.nix",
		"runtime/hanzod/default.nix",
		"hardware/amd/default.nix",
		"hardware/arm64/default.nix",
		"apps/compatibility/default.nix",
		"apps/registry/default.nix",
		"apps/bundles/default.nix",
		"apps/packages/default.nix",
		"node/default.nix",
		"node/grid.nix",
		"node/host-hygiene.nix",
		"node/mem-io-tuning.nix",
		"node/accelerators.nix",
		"node/native-services.nix",
		"node/si-at-home.nix",
		"node/hw-bc250.nix",
		"node/hw-rog-ally-x.nix",
		"node/hw-gaming-pc.nix",
		"sandbox/default.nix",
		"distroless/default.nix",
		"sandbox/tools.nix",
	} {
		t.Run(file, func(t *testing.T) {
			s := read(t, file)
			if parse {
				run(t, "nix-instantiate", "--parse", file)
				return
			}
			for _, pair := range [][2]string{{"{", "}"}, {"[", "]"}} {
				if strings.Count(s, pair[0]) != strings.Count(s, pair[1]) {
					t.Errorf("unbalanced %s in %s", pair[0], file)
				}
			}
		})
	}
}

func TestRuntimeScripts(t *testing.T) {
	scripts := []string{"desktop/themes/hanzo-theme", "desktop/session/hanzo-session"}
	for _, pattern := range []string{"installers/*/*.sh", "installers/*.sh", "node/scripts/*.sh", "sandbox/*.sh", "apps/registry/*.sh", "tests/*.sh", "scripts/*.sh"} {
		paths, err := filepath.Glob(pattern)
		check(t, err)
		scripts = append(scripts, paths...)
	}
	for _, script := range scripts {
		if _, err := os.Stat(script); err != nil {
			t.Fatal(err)
		}
		run(t, "bash", "-n", script)
	}
	if installed("shellcheck") {
		run(t, "shellcheck", append([]string{"-S", "warning"}, []string{"installers/linux/install.sh", "installers/linux/apply-host-overlay.sh", "installers/linux/rollback.sh", "installers/linux/uninstall.sh", "installers/native/install.sh", "desktop/session/hanzo-session", "node/scripts/hanzo-build.sh", "node/scripts/hanzo-win-ondemand.sh"}...)...)
	}
}
