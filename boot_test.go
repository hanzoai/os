// SPDX-License-Identifier: MIT OR Apache-2.0

package hanzo_test

import (
	"bytes"
	"encoding/json"
	"errors"
	"flag"
	"image/png"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var capture = flag.String("desktop-output", "", "save the screenshot from a disposable, network-isolated Hanzo OS desktop guest")

// Start only from the logged-in guest session after the compositor and both
// services report ready. A normal build must never contact the host daemon.
func TestDesktopBoot(t *testing.T) {
	if *capture == "" {
		t.Skip("requires an isolated Hanzo OS desktop guest")
	}
	if os.Geteuid() == 0 || os.Getenv("WAYLAND_DISPLAY") == "" || strings.TrimSpace(run(t, "id", "-un")) != "hanzo" {
		t.Fatal("run inside the guest desktop session")
	}
	requireFile(t, "/etc/os-release", "Hanzo OS")
	ifaces, err := net.Interfaces()
	check(t, err)
	for _, i := range ifaces {
		if i.Flags&net.FlagUp != 0 && i.Flags&net.FlagLoopback == 0 {
			t.Fatalf("guest has an active network interface: %s", i.Name)
		}
	}
	for _, name := range []string{"Hyprland", "quickshell"} {
		run(t, "pgrep", "-x", name)
	}
	for _, svc := range []string{"hanzod.service", "hanzo-appd.service"} {
		if strings.TrimSpace(run(t, "systemctl", "is-active", svc)) != "active" {
			t.Fatalf("inactive %s", svc)
		}
	}
	tr := &http.Transport{}
	defer tr.CloseIdleConnections()
	client := &http.Client{Transport: tr, Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	request := func(port, path, body string, status int) []byte {
		t.Helper()
		method := http.MethodGet
		if body != "" {
			method = http.MethodPost
		}
		req, err := http.NewRequestWithContext(t.Context(), method, "http://127.0.0.1:"+port+path, strings.NewReader(body))
		check(t, err)
		if body != "" {
			req.Header.Set("Content-Type", "application/json")
		}
		resp, err := client.Do(req)
		check(t, err)
		defer resp.Body.Close()
		data, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
		check(t, err)
		if resp.StatusCode != status || len(data) == 0 {
			t.Fatalf("%s %s: HTTP %d, %d bytes", port, path, resp.StatusCode, len(data))
		}
		return data
	}
	for _, port := range []string{"3690", "3695"} {
		request(port, "/healthz", "", 200)
		var status map[string]any
		check(t, json.Unmarshal(request(port, "/v1/ai/status", "", 200), &status))
		if status["mode"] == "bridge" && status["inference_configured"] != false {
			t.Fatal("standby bridge must report inference_configured=false")
		}
		if status["inference_ready"] != false || status["active_model"] != nil || status["inference_configured"] == true {
			t.Fatal("expected a standby guest")
		}
		var failure struct {
			Error   struct{ Code string }
			Choices json.RawMessage
		}
		check(t, json.Unmarshal(request(port, "/v1/chat/completions", `{"model":"nonexistent-local-model","messages":[{"role":"user","content":"ping"}]}`, 503), &failure))
		if failure.Error.Code != "local_inference_unavailable" || failure.Choices != nil {
			t.Fatal("standby returned a synthetic completion or an invalid reason")
		}
	}
	request("3695", "/v1/apps/install", `{"app":"chat"}`, 200)
	for _, id := range []string{"chat", "agents"} {
		var ent struct {
			Allowed   *bool
			Installed bool `json:"local_installed"`
		}
		check(t, json.Unmarshal(request("3695", "/v1/entitlements/check?app="+id, "", 200), &ent))
		if ent.Allowed == nil || *ent.Allowed != (id == "chat") || id == "chat" && !ent.Installed {
			t.Fatalf("incorrect entitlement for %s", id)
		}
	}
	contains(t, "chat", string(request("3695", "/apps/chat/", "", 200)), "HANZO CHAT")
	if strings.TrimSpace(run(t, "hanzo-desktop-open", "chat", "--print-url")) != "http://127.0.0.1:3695/apps/chat/" {
		t.Fatal("chat must open locally")
	}
	err = exec.CommandContext(t.Context(), "hanzo-desktop-open", "agents", "--print-url").Run()
	var exit *exec.ExitError
	if !errors.As(err, &exit) || exit.ExitCode() != 3 {
		t.Fatal("unentitled launcher must exit 3")
	}
	launchers, err := filepath.Glob("/run/current-system/sw/share/applications/hanzo-app-*.desktop")
	check(t, err)
	if len(launchers) != 99 {
		t.Fatalf("got %d launchers", len(launchers))
	}
	buf, err := exec.CommandContext(t.Context(), "grim", "-").Output()
	check(t, err)
	img, err := png.Decode(bytes.NewReader(buf))
	check(t, err)
	if img.Bounds().Empty() {
		t.Fatal("desktop screenshot is empty")
	}
	out, err := os.OpenFile(*capture, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	check(t, err)
	_, err = out.Write(buf)
	closeErr := out.Close()
	check(t, err)
	check(t, closeErr)
}
