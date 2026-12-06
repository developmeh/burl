package main

import (
	"path/filepath"
	"testing"

	"burl/builders/internal/run"
)

// With no settings file and no BURL_TRACE, a run is untouched: no trace,
// no readers, nothing shipped.
func TestTracedIsOffWithoutSettings(t *testing.T) {
	t.Setenv("BURL_UI_SETTINGS", filepath.Join(t.TempDir(), "none.json"))
	for _, k := range []string{"BURL_TRACE", "BURL_TRACE_ENDPOINT", "OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"} {
		t.Setenv(k, "")
	}
	w := &run.World{}
	traced(w)
	if w.Trace != nil || w.Ship != nil || w.Machine != nil || w.SlotsHeld != nil || w.MaxRSS != nil {
		t.Fatalf("tracing was turned on: %+v", w)
	}
	t.Setenv("BURL_TRACE", "1")
	t.Setenv("BURL_TRACE_ENDPOINT", "http://127.0.0.1:1")
	traced(w)
	if w.Trace == nil || w.Ship == nil {
		t.Fatal("BURL_TRACE=1 with an endpoint did not turn tracing on")
	}
}
