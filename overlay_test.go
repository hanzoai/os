// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"errors"
	"os"
	"testing"
)

func TestInstallerPlans(t *testing.T) {
	isolated(t)
	// Daemons often launch a guest without USER.
	t.Setenv("USER", "")
	check(t, os.Unsetenv("USER"))
	for _, profile := range []string{"linux", "dgx", "rocm", "cuda"} {
		out := run(t, "bash", "installers/linux/install.sh", "--dry-run", "--profile", profile, "--host-overlay", "--r8127-stability")
		contains(t, profile, out, "release-25.05", "90-hanzo-os-overlay.conf", "90-hanzo-os-r8127.conf",
			"live hanzod, hanzo-vm, and K3s services will NOT be restarted")
	}
	for _, plan := range []struct {
		path       string
		args, want []string
	}{
		{"linux/install.sh", []string{"--dry-run"}, []string{"GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, and running services will NOT be touched"}},
		{"linux/apply-host-overlay.sh", []string{"--dry-run"}, []string{"90-hanzo-os-overlay.conf"}},
		{"linux/rollback.sh", []string{"--dry-run", "--host-overlay"}, []string{"Dry-run rollback preview", "apply-host-overlay.sh --rollback"}},
		{"linux/uninstall.sh", []string{"--dry-run", "--host-overlay"}, []string{"GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, and Nix remain intact", "apply-host-overlay.sh --remove"}},
		{"native/install.sh", []string{"--dry-run"}, []string{"nixos-rebuild switch"}},
		{"migrate-evo-hanzo-os.sh", nil, []string{"DRY-RUN", "nixos-install --root /mnt --flake"}},
		{"iso/build-iso.sh", []string{"aarch64", "--dry-run"}, []string{"hanzo-os-iso-aarch64"}},
	} {
		args := append([]string{"installers/" + plan.path}, plan.args...)
		contains(t, plan.path, run(t, "bash", args...), plan.want...)
	}
}

func TestOverlayRollback(t *testing.T) {
	root := isolated(t) + "/root"
	check(t, os.MkdirAll(root+"/etc/sysctl.d", 0755))
	sysctl := root + "/etc/sysctl.d/90-hanzo-os-overlay.conf"
	const before = "# pre-existing sentinel\n"
	check(t, os.WriteFile(sysctl, []byte(before), 0644))
	overlay := func(action string, args ...string) {
		t.Helper()
		run(t, "bash", append([]string{"installers/linux/apply-host-overlay.sh", action, "--root", root}, args...)...)
	}
	absent := func(path string) {
		t.Helper()
		if _, err := os.Lstat(path); !errors.Is(err, os.ErrNotExist) {
			t.Errorf("expected %s to be absent, got %v", path, err)
		}
	}
	overlay("--apply", "--arch", "x86_64", "--r8127-stability")
	overlay("--check", "--arch", "x86_64", "--r8127-stability")
	requireFile(t, root+"/etc/sysctl.d/90-hanzo-os-overlay.conf", "vm.max_map_count = 1048576", "fs.inotify.max_user_watches = 1048576", "fs.file-max = 4194304", "net.ipv4.tcp_keepalive_time = 60")
	requireFile(t, root+"/etc/systemd/system/hanzod.service.d/90-hanzo-os-limits.conf", "LimitNOFILE=2097152")
	requireFile(t, root+"/etc/systemd/system/hanzo.service.d/90-hanzo-os-limits.conf", "LimitNOFILE=2097152")
	requireFile(t, root+"/etc/systemd/system/hanzo-vm.service.d/90-hanzo-os-limits.conf", "LimitNOFILE=2097152")
	requireFile(t, root+"/etc/systemd/system.conf.d/90-hanzo-os-limits.conf", "DefaultLimitNOFILE=2097152")
	requireFile(t, root+"/etc/security/limits.d/90-hanzo-os-nofile.conf", "nofile 2097152")
	requireFile(t, root+"/etc/systemd/system/earlyoom.service.d/90-hanzo-os.conf", "hanzod|hanzo-vm|cloud-hypervisor", "gnome-shell")
	requireFile(t, root+"/etc/systemd/system/hanzo-vm.slice", "ManagedOOMPreference=avoid")
	requireFile(t, root+"/etc/systemd/system/build.slice", "ManagedOOMMemoryPressure=kill")
	requireFile(t, root+"/etc/tmpfiles.d/90-hanzo-os-mm.conf", "w /sys/kernel/mm/lru_gen/enabled - - - - 7")
	requireFile(t, root+"/etc/modprobe.d/90-hanzo-os-r8127.conf", "options r8127 eee_enable=0 aspm=0")
	overlay("--rollback")
	if read(t, sysctl) != before {
		t.Fatal("rollback lost the original file")
	}
	absent(root + "/etc/systemd/system/hanzo-vm.slice")
	overlay("--apply", "--arch", "aarch64")
	requireFile(t, root+"/etc/tmpfiles.d/90-hanzo-os-mm.conf", "w /sys/kernel/mm/lru_gen/enabled - - - - 3")
	overlay("--remove")
	absent(sysctl)
	absent(root + "/etc/systemd/system/build.slice")
}
