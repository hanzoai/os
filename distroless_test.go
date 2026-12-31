// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"archive/tar"
	"bufio"
	"compress/gzip"
	"encoding/json"
	"io"
	"maps"
	"os"
	"os/exec"
	"path"
	"regexp"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestImageDefinitions(t *testing.T) {
	const file = "distroless/default.nix"
	requireFile(t, file, "created = \"1970-01-01T00:00:01Z\"",
		"nonrootUid = \"65532\"",
		"nonrootGid = \"65532\"",
		"ca-certificates.crt",
		"ca-bundle.crt",
		"usr/share/zoneinfo",
		"etc/nsswitch.conf",
		"chmod 1777 tmp",
		"versionAtLeast pkgs.openssl.version \"3.5.0\"",
		"distroless-static",
		"distroless-cc",
		"distroless-base",
		"oci.hanzo.ai/hanzoai/os")
	reject(t, file, strings.ToLower(read(t, file)), "gcr.io/distroless", "debian", "apt-get", "ghcr.io")
	requireFile(t, "flake.nix", "import ./distroless")
}

type entry struct {
	kind       byte
	mode       int64
	uid, gid   int
	size       int64
	link, text string
}
type layer map[string]entry

func untar(t *testing.T, r io.Reader, visit func(*tar.Header, io.Reader)) {
	t.Helper()
	br := bufio.NewReader(r)
	magic, _ := br.Peek(2)
	r = br
	if string(magic) == "\x1f\x8b" {
		gz, err := gzip.NewReader(br)
		check(t, err)
		defer gz.Close()
		r = gz
	}
	tr := tar.NewReader(r)
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		check(t, err)
		visit(h, tr)
	}
	_, err := io.Copy(io.Discard, r)
	check(t, err)
}

// Inspect each layer in memory. No extraction or writes into the guest.
func inspect(t *testing.T, file string) layer {
	t.Helper()
	f, err := os.Open(file)
	check(t, err)
	defer f.Close()
	blobs := map[string][]byte{}
	layers := map[string]layer{}
	untar(t, f, func(h *tar.Header, r io.Reader) {
		if !h.FileInfo().Mode().IsRegular() {
			return
		}
		name := path.Clean(h.Name)
		br := bufio.NewReader(r)
		first, _ := br.Peek(1)
		if strings.HasSuffix(name, ".json") || string(first) == "{" || string(first) == "[" {
			if h.Size > 4<<20 {
				t.Fatalf("%s metadata is too large", name)
			}
			data, err := io.ReadAll(br)
			check(t, err)
			blobs[name] = data
			return
		}
		if !strings.HasSuffix(name, ".tar") && !strings.HasSuffix(name, ".tar.gz") && !strings.HasPrefix(name, "blobs/sha256/") {
			return
		}
		contents := layer{}
		untar(t, br, func(h *tar.Header, r io.Reader) {
			name := path.Clean("/" + h.Name)
			e := entry{kind: h.Typeflag, mode: h.Mode & 07777, uid: h.Uid, gid: h.Gid, size: h.Size, link: h.Linkname}
			switch path.Base(name) {
			case "ca-certificates.crt", "ca-bundle.crt", "passwd", "group", "nsswitch.conf", "os-release":
				if e.size > 2<<20 {
					t.Fatalf("%s too large", name)
				}
				data, err := io.ReadAll(r)
				check(t, err)
				e.text = string(data)
			}
			contents[name] = e
		})
		layers[name] = contents
	})
	var manifest []struct {
		Config string
		Layers []string
	}
	check(t, json.Unmarshal(blobs["manifest.json"], &manifest))
	if len(manifest) != 1 || len(manifest[0].Layers) == 0 {
		t.Fatal("expected one layered image")
	}
	var cfg struct {
		Created          time.Time
		OS, Architecture string
		Config           struct {
			User            string
			Env, Entrypoint []string
		}
	}
	check(t, json.Unmarshal(blobs[path.Clean(manifest[0].Config)], &cfg))
	if !cfg.Created.Equal(time.Unix(1, 0)) || cfg.OS != "linux" || cfg.Architecture != runtime.GOARCH || cfg.Config.User != "65532:65532" || !slices.Contains(cfg.Config.Env, "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt") {
		t.Fatalf("unexpected image configuration for %s", file)
	}
	fs := layer{}
	for _, name := range manifest[0].Layers {
		l, ok := layers[path.Clean(name)]
		if !ok {
			t.Fatalf("image has no layer %s", name)
		}
		maps.Copy(fs, l)
	}
	if _, ok := fs["/bin/tini"]; ok && !slices.Equal(cfg.Config.Entrypoint, []string{"/bin/tini", "--"}) {
		t.Errorf("unexpected entrypoint for %s", file)
	}
	return fs
}

func (l layer) file(t *testing.T, name string) (string, entry) {
	t.Helper()
	parts := strings.Split(path.Clean("/"+name), "/")
	current := "/"
	hops := 0
	for len(parts) > 0 {
		current = path.Join(current, parts[0])
		parts = parts[1:]
		e := l[current]
		if e.kind != tar.TypeSymlink && e.kind != tar.TypeLink {
			continue
		}
		hops++
		if hops > 40 {
			t.Fatalf("link cycle at %s", name)
		}
		current = path.Dir(current)
		if path.IsAbs(e.link) || e.kind == tar.TypeLink {
			current = "/"
		}
		parts = append(strings.Split(e.link, "/"), parts...)
	}
	found, ok := l[current]
	if !ok || found.kind != tar.TypeReg {
		t.Fatalf("missing image file %s (resolved to %s)", name, current)
	}
	return current, found
}

func (l layer) storePath(t *testing.T, name string) string {
	t.Helper()
	resolved, _ := l.file(t, name)
	if !strings.HasPrefix(resolved, "/nix/store/") {
		t.Fatalf("%s did not resolve to a Nix store path", name)
	}
	return resolved
}

func TestLayerLinks(t *testing.T) {
	l := layer{"/bin": {kind: tar.TypeSymlink, link: "usr/bin"}, "/usr/bin/tool": {kind: tar.TypeSymlink, link: "/nix/store/tool"}, "/nix/store/tool": {kind: tar.TypeLink, link: "nix/store/real"}, "/nix/store/real": {kind: tar.TypeReg}}
	if l.storePath(t, "bin/tool") != "/nix/store/real" {
		t.Fatal("link resolution escaped the image")
	}
}

func verifyLayer(t *testing.T, name string, l layer) {
	t.Helper()
	tmp, home := l["/tmp"], l["/home/nonroot"]
	if tmp.kind != tar.TypeDir || tmp.mode != 01777 || home.kind != tar.TypeDir || home.uid != 65532 || home.gid != 65532 {
		t.Errorf("%s: unsafe tmp or home", name)
	}
	for file, expected := range map[string][]string{
		"etc/ssl/certs/ca-certificates.crt": {"BEGIN CERTIFICATE"},
		"etc/ssl/certs/ca-bundle.crt":       {"BEGIN CERTIFICATE"},
		"etc/passwd":                        {"root:x:0:0:", "nonroot:x:65532:65532:", "nobody:x:65534:65534:"},
		"etc/group":                         {"root:x:0:", "nonroot:x:65532:", "nobody:x:65534:"},
		"etc/nsswitch.conf":                 {"hosts: files dns"}, "etc/os-release": {"ID=hanzo"},
	} {
		_, e := l.file(t, file)
		contains(t, file, e.text, expected...)
		if file == "etc/os-release" {
			reject(t, file, strings.ToLower(e.text), "debian")
		}
	}
	if _, e := l.file(t, "usr/share/zoneinfo/UTC"); e.size == 0 {
		t.Error("empty UTC timezone")
	}
	if name != "base" {
		for _, f := range strings.Fields("bin/sh usr/bin/sh bin/bash usr/bin/bash bin/ash bin/dash bin/busybox usr/bin/apt usr/bin/apt-get usr/bin/dpkg") {
			if _, ok := l["/"+f]; ok {
				t.Errorf("%s contains %s", name, f)
			}
		}
	}
	for file := range l {
		if name == "static" && strings.Contains(path.Base(file), "libc.so") {
			t.Errorf("static contains %s", file)
		}
		if rest, ok := strings.CutPrefix(file, "/nix/store/"); ok {
			top, _, _ := strings.Cut(rest, "/")
			if strings.Contains(top, "-bash-") || name != "base" && slices.ContainsFunc([]string{"-busybox-", "-dash-", "-zsh-", "-coreutils-"}, func(s string) bool { return strings.Contains(top, s) }) {
				t.Fatalf("%s contains %s", name, top)
			}
		}
	}
}

func TestDistribution(t *testing.T) {
	if !installed("nix") {
		t.Skip("the current guest lacks Nix")
	}
	build := func(name string) layer {
		l := inspect(t, nixBuild(t, "distroless-"+name))
		verifyLayer(t, name, l)
		return l
	}
	build("static")
	cc := build("cc")
	loader := map[string]string{"amd64": "lib64/ld-linux-x86-64.so.2", "arm64": "lib/ld-linux-aarch64.so.1"}
	cc.file(t, loader[runtime.GOARCH])
	cc.file(t, "etc/ssl/openssl.cnf")
	for _, lib := range strings.Fields("libc.so.6 libgcc_s.so.1 libstdc++.so.6 libz.so.1 libssl.so.3 libcrypto.so.3") {
		cc.file(t, "lib/"+lib)
	}
	base := build("base")
	base.file(t, "usr/bin/env")
	base.file(t, "bin/busybox")
	base.file(t, "bin/sh")
	version := func(s string) {
		m := regexp.MustCompile(`OpenSSL[ /]([0-9]+)\.([0-9]+)\.[0-9]+`).FindStringSubmatch(s)
		if m == nil {
			t.Fatalf("OpenSSL version missing: %s", s)
		}
		major, _ := strconv.Atoi(m[1])
		minor, _ := strconv.Atoi(m[2])
		if major < 3 || major == 3 && minor < 5 {
			t.Errorf("requires OpenSSL 3.5+, got %s", m[0])
		}
	}
	openssl := func(args ...string) string {
		cmd := exec.CommandContext(t.Context(), base.storePath(t, "bin/openssl"), args...)
		cmd.Env = append(os.Environ(), "LD_LIBRARY_PATH="+path.Dir(cc.storePath(t, "lib/libcrypto.so.3")))
		out, err := cmd.CombinedOutput()
		check(t, err)
		return string(out)
	}
	version(openssl("version", "-a"))
	contains(t, "KEMs", openssl("list", "-kem-algorithms"), "ML-KEM-512", "ML-KEM-768", "ML-KEM-1024")
	contains(t, "signatures", openssl("list", "-signature-algorithms"), "ML-DSA-44", "ML-DSA-65", "ML-DSA-87")
	contains(t, "groups", openssl("list", "-tls-groups"), "MLKEM1024")
	version(run(t, base.storePath(t, "bin/curl"), "-V"))
	shell := exec.CommandContext(t.Context(), base.storePath(t, "bin/sh"))
	shell.Args[0] = "sh"
	check(t, shell.Run())
	contains(t, "tini", strings.ToLower(run(t, base.storePath(t, "bin/tini"), "--version")), "tini")
}
