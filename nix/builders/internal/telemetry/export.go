package telemetry

import (
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Settings is where spans go, resolved as ADR-0044 §4 resolves them for
// burl-ui and burl-mcp, so one switch in burl-ui's panel covers this
// machine's burl-route too.
type Settings struct {
	Enabled  bool
	Endpoint string // the finished URL, /v1/traces included
	CAFile   string
}

// SettingsPath is burl-ui's settings.json: BURL_UI_SETTINGS, else
// ${XDG_CONFIG_HOME:-~/.config}/burl/settings.json.
func SettingsPath(getenv func(string) (string, bool)) string {
	if v, ok := getenv("BURL_UI_SETTINGS"); ok && v != "" {
		return v
	}
	base, _ := getenv("XDG_CONFIG_HOME")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, ".config")
	}
	return filepath.Join(base, "burl", "settings.json")
}

type fileSettings struct {
	Enabled  bool   `json:"tracing_enabled"`
	Endpoint string `json:"tracing_endpoint"`
	CAFile   string `json:"tracing_ca_file"`
}

func expandTilde(p string) string {
	if p != "~" && !strings.HasPrefix(p, "~/") {
		return p
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, strings.TrimPrefix(p, "~"))
}

func tracesURL(base string) string { return strings.TrimRight(base, "/") + "/v1/traces" }

// Resolve is ADR-0044 §4's chain: BURL_TRACE, BURL_TRACE_ENDPOINT and
// BURL_TRACE_CA_FILE, then the OTEL_* variables, then settings.json, then
// off. An OTEL_* endpoint says where to send, never whether: the switch is
// BURL_TRACE when it is set at all, and tracing_enabled otherwise. A
// protocol other than http/json, or OTEL_SDK_DISABLED=true, is off.
func Resolve(getenv func(string) (string, bool), settingsPath string) Settings {
	var f fileSettings
	if raw, err := os.ReadFile(settingsPath); err == nil {
		_ = json.Unmarshal(raw, &f)
	}
	get := func(k string) string { v, _ := getenv(k); return v }
	var s Settings
	switch {
	case get("BURL_TRACE_ENDPOINT") != "":
		s.Endpoint = tracesURL(get("BURL_TRACE_ENDPOINT"))
	case get("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT") != "":
		s.Endpoint = get("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT")
	case get("OTEL_EXPORTER_OTLP_ENDPOINT") != "":
		s.Endpoint = tracesURL(get("OTEL_EXPORTER_OTLP_ENDPOINT"))
	case f.Endpoint != "":
		s.Endpoint = tracesURL(f.Endpoint)
	}
	switch {
	case get("BURL_TRACE_CA_FILE") != "":
		s.CAFile = get("BURL_TRACE_CA_FILE")
	case get("OTEL_EXPORTER_OTLP_CERTIFICATE") != "":
		s.CAFile = get("OTEL_EXPORTER_OTLP_CERTIFICATE")
	case f.CAFile != "":
		s.CAFile = expandTilde(f.CAFile)
	}
	gate := f.Enabled // rule:telgate
	if v, ok := getenv("BURL_TRACE"); ok {
		v = strings.ToLower(v)
		gate = v != "" && v != "0" && v != "false"
	}
	proto := get("OTEL_EXPORTER_OTLP_PROTOCOL")
	s.Enabled = gate && s.Endpoint != "" &&
		!strings.EqualFold(get("OTEL_SDK_DISABLED"), "true") &&
		(proto == "" || proto == "http/json")
	return s
}

// Post sends one OTLP/JSON body, once, and gives up at timeout. There is
// no retry: the export runs after the build and nobody waits on it, so a
// lost batch costs one run's record and nothing else (ADR-0068 §5).
func Post(s Settings, body []byte, timeout time.Duration) error {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	if s.CAFile != "" {
		pem, err := os.ReadFile(s.CAFile)
		if err != nil {
			return err
		}
		pool := x509.NewCertPool()
		if !pool.AppendCertsFromPEM(pem) {
			return fmt.Errorf("%s holds no certificate", s.CAFile)
		}
		tr.TLSClientConfig = &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS12}
	}
	client := &http.Client{Transport: tr, Timeout: timeout}
	resp, err := client.Post(s.Endpoint, "application/json", bytes.NewReader(body))
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<16))
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("the collector answered %s", resp.Status)
	}
	return nil
}
