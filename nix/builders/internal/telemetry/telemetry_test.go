package telemetry

import (
	"encoding/json"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"
)

func env(m map[string]string) func(string) (string, bool) {
	return func(k string) (string, bool) { v, ok := m[k]; return v, ok }
}

func writeSettings(t *testing.T, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "settings.json")
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

// ADR-0044 §4's chain: BURL_TRACE* over OTEL_* over settings.json over off.
// An ambient OTEL endpoint never switches tracing on by itself.
func TestResolveFollowsADR0044(t *testing.T) {
	on := writeSettings(t, `{"tracing_enabled":true,"tracing_endpoint":"https://c:4318/","tracing_ca_file":"~/ca.crt"}`)
	off := writeSettings(t, `{"tracing_enabled":false,"tracing_endpoint":"https://c:4318"}`)
	home, _ := os.UserHomeDir()
	for _, c := range []struct {
		name     string
		env      map[string]string
		path     string
		enabled  bool
		endpoint string
		ca       string
	}{
		{"settings on", nil, on, true, "https://c:4318/v1/traces", filepath.Join(home, "ca.crt")},
		{"settings off", nil, off, false, "https://c:4318/v1/traces", ""},
		{"no settings file", nil, filepath.Join(t.TempDir(), "none.json"), false, "", ""},
		{"BURL_TRACE=0 beats settings", map[string]string{"BURL_TRACE": "0"}, on, false, "https://c:4318/v1/traces", filepath.Join(home, "ca.crt")},
		{"BURL_TRACE=1 turns settings off on", map[string]string{"BURL_TRACE": "1"}, off, true, "https://c:4318/v1/traces", ""},
		{"ambient OTEL endpoint alone stays off", map[string]string{"OTEL_EXPORTER_OTLP_ENDPOINT": "http://o:4318"}, off, false, "http://o:4318/v1/traces", ""},
		{"BURL_TRACE_ENDPOINT is a base", map[string]string{"BURL_TRACE_ENDPOINT": "https://b:1", "OTEL_EXPORTER_OTLP_ENDPOINT": "http://o:4318"}, on, true, "https://b:1/v1/traces", filepath.Join(home, "ca.crt")},
		{"per-signal endpoint as-is", map[string]string{"OTEL_EXPORTER_OTLP_TRACES_ENDPOINT": "http://o:9/x"}, on, true, "http://o:9/x", filepath.Join(home, "ca.crt")},
		{"CA from BURL_TRACE_CA_FILE", map[string]string{"BURL_TRACE_CA_FILE": "/b.crt", "OTEL_EXPORTER_OTLP_CERTIFICATE": "/o.crt"}, on, true, "https://c:4318/v1/traces", "/b.crt"},
		{"SDK disabled", map[string]string{"OTEL_SDK_DISABLED": "TRUE"}, on, false, "https://c:4318/v1/traces", filepath.Join(home, "ca.crt")},
		{"protobuf refused", map[string]string{"OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf"}, on, false, "https://c:4318/v1/traces", filepath.Join(home, "ca.crt")},
	} {
		s := Resolve(env(c.env), c.path)
		if s.Enabled != c.enabled || s.Endpoint != c.endpoint || s.CAFile != c.ca {
			t.Errorf("%s: got %+v, want enabled=%v endpoint=%q ca=%q", c.name, s, c.enabled, c.endpoint, c.ca)
		}
	}
}

func TestSettingsPathHonorsBurlUISettings(t *testing.T) {
	if got := SettingsPath(env(map[string]string{"BURL_UI_SETTINGS": "/x.json"})); got != "/x.json" {
		t.Fatalf("%q", got)
	}
	if got := SettingsPath(env(map[string]string{"XDG_CONFIG_HOME": "/cfg"})); got != "/cfg/burl/settings.json" {
		t.Fatalf("%q", got)
	}
}

// ADR-0044 §6: hex ids, integer enums, quoted int64s, lowerCamelCase, and
// an attribute typed by its Go value.
func TestEncodeIsOTLPJSON(t *testing.T) {
	clock := time.Unix(1_800_000_000, 5)
	tr := New(func() time.Time { return clock })
	root := tr.Root("burl.route.run")
	root.Set("burl.route.kind", "boxcheck")
	root.Set("burl.route.exit_code", 3)
	root.Set("burl.machine.load1", 5.5)
	root.Set("burl.route.pinned", false)
	c := tr.Start("burl.route.consider")
	clock = clock.Add(2 * time.Second)
	tr.End(c)
	root.Error = true
	tr.End(root)

	body, err := Encode(tr, Resource("burl-route", "laptop"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		ResourceSpans []struct {
			Resource struct {
				Attributes []map[string]any `json:"attributes"`
			} `json:"resource"`
			ScopeSpans []struct {
				Spans []map[string]any `json:"spans"`
			} `json:"scopeSpans"`
		} `json:"resourceSpans"`
	}
	if err := json.Unmarshal(body, &doc); err != nil {
		t.Fatalf("%v: %s", err, body)
	}
	spans := doc.ResourceSpans[0].ScopeSpans[0].Spans
	if len(spans) != 2 {
		t.Fatalf("%d spans: %s", len(spans), body)
	}
	hex32, hex16 := regexp.MustCompile(`^[0-9a-f]{32}$`), regexp.MustCompile(`^[0-9a-f]{16}$`)
	byName := map[string]map[string]any{}
	for _, s := range spans {
		byName[s["name"].(string)] = s
		if !hex32.MatchString(s["traceId"].(string)) || !hex16.MatchString(s["spanId"].(string)) {
			t.Errorf("ids not hex: %v %v", s["traceId"], s["spanId"])
		}
		if _, ok := s["kind"].(float64); !ok {
			t.Errorf("kind is not an integer: %#v", s["kind"])
		}
		if _, ok := s["startTimeUnixNano"].(string); !ok {
			t.Errorf("startTimeUnixNano is not a string: %#v", s["startTimeUnixNano"])
		}
	}
	r, ch := byName["burl.route.run"], byName["burl.route.consider"]
	if ch["parentSpanId"] != r["spanId"] || ch["traceId"] != r["traceId"] {
		t.Fatalf("the consider span is not the run's child: %s", body)
	}
	if _, has := r["parentSpanId"]; has {
		t.Fatalf("the root has a parent: %v", r["parentSpanId"])
	}
	if ch["endTimeUnixNano"] != "1800000002000000005" {
		t.Fatalf("end %v", ch["endTimeUnixNano"])
	}
	if st := r["status"].(map[string]any); st["code"] != float64(2) {
		t.Fatalf("an errored root's status is %v, want code 2", st)
	}
	want := map[string]string{
		`"burl.route.kind"`:      `{"stringValue":"boxcheck"}`,
		`"burl.route.exit_code"`: `{"intValue":"3"}`,
		`"burl.machine.load1"`:   `{"doubleValue":5.5}`,
		`"burl.route.pinned"`:    `{"boolValue":false}`,
	}
	for k, v := range want {
		if !strings.Contains(string(body), `"key":`+k+`,"value":`+v) {
			t.Errorf("missing %s=%s in %s", k, v, body)
		}
	}
	for _, k := range []string{`"service.name"`, `"host.name"`, `"telemetry.sdk.language"`} {
		if !strings.Contains(string(body), `"key":`+k) {
			t.Errorf("resource lacks %s", k)
		}
	}
}

// A nil trace is tracing off: every method is a no-op and nothing panics.
func TestANilTraceIsOff(t *testing.T) {
	var tr *Trace
	s := tr.Root("x")
	s.Set("a", 1)
	tr.End(tr.Start("y"))
	tr.End(s)
	MachineStat{}.Put(s)
}

func TestReadLocal(t *testing.T) {
	p := t.TempDir()
	os.WriteFile(filepath.Join(p, "meminfo"), []byte("MemTotal:       16000000 kB\nMemFree:  1 kB\nMemAvailable:   12890228 kB\n"), 0o644)
	os.WriteFile(filepath.Join(p, "loadavg"), []byte("1.61 1.65 1.99 6/3439 2621717\n"), 0o644)
	m := ReadLocal(p)
	if !m.OK || m.MemAvailable != 12890228*1024 || m.MemTotal != 16000000*1024 || m.Load1 != 1.61 || m.Age != 0 {
		t.Fatalf("%+v", m)
	}
	if ReadLocal(t.TempDir()).OK {
		t.Fatal("an empty /proc read as OK")
	}
}

// The fleet pane's kwike reader's buildbox.stat, as it sits on disk.
func TestReadStatFile(t *testing.T) {
	p := filepath.Join(t.TempDir(), "stat.json")
	os.WriteFile(p, []byte(`{"id":"x","type":"buildbox.stat","payload":{"load1":5.89,"load5":8.02,"mem_available_kb":31719524,"mem_total_kb":49203292,"builds":8,"login":"free"},"timestamp":"2026-12-05T03:18:07.388635011Z"}`), 0o644)
	now, _ := time.Parse(time.RFC3339, "2026-12-05T03:18:37Z")
	m := ReadStatFile(p, now)
	if !m.OK || m.MemAvailable != 31719524*1024 || m.MemTotal != 49203292*1024 || m.Load1 != 5.89 {
		t.Fatalf("%+v", m)
	}
	if m.Age < 29*time.Second || m.Age > 30*time.Second {
		t.Fatalf("age %v", m.Age)
	}
	if ReadStatFile(filepath.Join(t.TempDir(), "none"), now).OK || ReadStatFile("", now).OK {
		t.Fatal("a missing stat file read as OK")
	}
	// The desk's stat carries gpu fields (plan 281, FLEETGPU); they are
	// not read here, and must not stop the rest being read.
	os.WriteFile(p, []byte(`{"id":"x","type":"buildbox.stat","payload":{"load1":5.89,"load5":8.02,"mem_available_kb":31719524,"mem_total_kb":49203292,"builds":8,"jobs":[],"gpu_name":"NVIDIA GeForce RTX 3060","gpu_util_pct":37,"gpu_mem_used_mib":2150,"gpu_mem_total_mib":12288,"login":"free"},"timestamp":"2026-12-05T03:18:07.388635011Z"}`), 0o644)
	if m := ReadStatFile(p, now); !m.OK || m.MemAvailable != 31719524*1024 || m.Load1 != 5.89 {
		t.Fatalf("a stat with gpu fields: %+v", m)
	}
}

// An unread machine puts nothing on the span, so a query cannot read a
// missing reading as an idle machine.
func TestPutLeavesAMissingReadingAbsent(t *testing.T) {
	tr := New(time.Now)
	s := tr.Root("r")
	MachineStat{}.Put(s)
	if len(s.Attrs) != 0 {
		t.Fatalf("%+v", s.Attrs)
	}
	MachineStat{OK: true, MemAvailable: 10, MemTotal: 20, Load1: 1.5, Age: 3 * time.Second}.Put(s)
	got := map[string]any{}
	for _, a := range s.Attrs {
		got[a.Key] = a.Val
	}
	if got["burl.machine.mem_available_bytes"] != int64(10) || got["burl.machine.load1"] != 1.5 || got["burl.machine.stat_age_s"] != int64(3) {
		t.Fatalf("%v", got)
	}
}

// Slots held are counted off /proc/locks by device and inode, never by
// taking a lock. A blocked waiter's line ("->") is not a holder.
func TestHeldCount(t *testing.T) {
	dir := t.TempDir()
	var paths []string
	for _, n := range []string{"a", "b", "c"} {
		p := filepath.Join(dir, n)
		os.WriteFile(p, nil, 0o644)
		paths = append(paths, p)
	}
	ids := func(p string) string {
		maj, min, ino := devIno(p)
		return strings.Join([]string{hex2(maj), hex2(min), itoa(ino)}, ":")
	}
	locks := "1: FLOCK  ADVISORY  WRITE 100 " + ids(paths[0]) + " 0 EOF\n" +
		"1: -> FLOCK  ADVISORY  WRITE 101 " + ids(paths[1]) + " 0 EOF\n" +
		"2: POSIX  ADVISORY  WRITE 102 " + ids(paths[2]) + " 0 EOF\n" +
		"3: FLOCK  ADVISORY  WRITE 103 " + ids(paths[2]) + " 0 EOF\n"
	lf := filepath.Join(dir, "locks")
	os.WriteFile(lf, []byte(locks), 0o644)
	if got := HeldCount(lf, paths); got != 2 {
		t.Fatalf("held %d, want 2", got)
	}
	if got := HeldCount(filepath.Join(dir, "nolocks"), paths); got != -1 {
		t.Fatalf("an unreadable /proc/locks counted %d, want -1", got)
	}
}

// Post sends the body as JSON over TLS trusting only the CA file, and
// gives up at its timeout.
func TestPost(t *testing.T) {
	var got []byte
	var ctype string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got, _ = io.ReadAll(r.Body)
		ctype = r.Header.Get("Content-Type")
		if r.URL.Path != "/v1/traces" {
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	ca := filepath.Join(t.TempDir(), "ca.crt")
	os.WriteFile(ca, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: srv.Certificate().Raw}), 0o644)
	s := Settings{Enabled: true, Endpoint: srv.URL + "/v1/traces", CAFile: ca}
	if err := Post(s, []byte(`{"resourceSpans":[]}`), 2*time.Second); err != nil {
		t.Fatal(err)
	}
	if string(got) != `{"resourceSpans":[]}` || ctype != "application/json" {
		t.Fatalf("%q %q", got, ctype)
	}
	// Without the CA the server is not trusted.
	if err := Post(Settings{Enabled: true, Endpoint: s.Endpoint}, []byte("{}"), 2*time.Second); err == nil {
		t.Fatal("posted to an untrusted server")
	}
	// A server that never answers is cut off at the timeout.
	release := make(chan struct{})
	hang := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-release }))
	defer hang.Close()
	defer close(release)
	start := time.Now()
	if err := Post(Settings{Enabled: true, Endpoint: hang.URL}, []byte("{}"), 300*time.Millisecond); err == nil {
		t.Fatal("a hung server read as a success")
	}
	if d := time.Since(start); d > 2*time.Second {
		t.Fatalf("Post took %v past a 300 ms timeout", d)
	}
}

func hex2(n uint64) string { return strconvFormat(n, 16, 2) }
func itoa(n uint64) string { return strconvFormat(n, 10, 0) }

func strconvFormat(n uint64, base, width int) string {
	s := strconv.FormatUint(n, base)
	for len(s) < width {
		s = "0" + s
	}
	return s
}
