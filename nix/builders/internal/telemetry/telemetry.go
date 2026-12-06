// Package telemetry is burl-route's spans (ADR-0068): one trace per run,
// built in memory while the run works and exported once it ends, as
// OTLP/JSON over HTTP (ADR-0044 §6), with nothing outside Go's standard
// library.
//
// A nil *Trace is tracing off. Every method on it, and on the nil *Span
// it hands out, does nothing, so a run calls them unconditionally.
package telemetry

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Attr is one attribute. Val is a string, an int64, a float64 or a bool;
// Set converts the other integer types to int64.
type Attr struct {
	Key string
	Val any
}

// Span is one span. Start and End are on the trace's clock.
type Span struct {
	Name           string
	ID, Parent     [8]byte
	Start, End     time.Time
	Attrs          []Attr
	Error          bool
	trace          *Trace
	ended, hasPrnt bool
}

// Trace is one run's spans.
type Trace struct {
	mu    sync.Mutex
	ID    [16]byte
	now   func() time.Time
	root  *Span
	spans []*Span
}

// New starts a trace on the given clock.
func New(now func() time.Time) *Trace {
	t := &Trace{now: now}
	_, _ = rand.Read(t.ID[:])
	return t
}

func (t *Trace) span(name string, parent *Span) *Span {
	s := &Span{Name: name, Start: t.now(), trace: t}
	_, _ = rand.Read(s.ID[:])
	if parent != nil {
		s.Parent, s.hasPrnt = parent.ID, true
	}
	t.spans = append(t.spans, s)
	return s
}

// Root starts the trace's root span. Called once, first.
func (t *Trace) Root(name string) *Span {
	if t == nil {
		return nil
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.root = t.span(name, nil)
	return t.root
}

// Start starts a child of the root span.
func (t *Trace) Start(name string) *Span {
	if t == nil {
		return nil
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.span(name, t.root)
}

// End ends a span now. A span already ended keeps its first end.
func (t *Trace) End(s *Span) {
	if t == nil || s == nil {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if !s.ended {
		s.End, s.ended = t.now(), true
	}
}

// Spans is every span, in the order each started.
func (t *Trace) Spans() []*Span {
	if t == nil {
		return nil
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	return append([]*Span(nil), t.spans...)
}

// Set sets an attribute, replacing one of the same key.
func (s *Span) Set(key string, v any) {
	if s == nil {
		return
	}
	switch n := v.(type) {
	case int:
		v = int64(n)
	case int32:
		v = int64(n)
	case uint64:
		v = int64(n)
	case time.Duration:
		v = n.Milliseconds()
	}
	s.trace.mu.Lock()
	defer s.trace.mu.Unlock()
	for i := range s.Attrs {
		if s.Attrs[i].Key == key {
			s.Attrs[i].Val = v
			return
		}
	}
	s.Attrs = append(s.Attrs, Attr{key, v})
}

// Resource is the resource every burl-route trace carries (ADR-0044 §6's
// semantic-convention names): the service, the machine and the SDK.
func Resource(service, host string) []Attr {
	return []Attr{
		{"service.name", service},
		{"host.name", host},
		{"telemetry.sdk.name", "burl-route"},
		{"telemetry.sdk.language", "go"},
	}
}

// HostName is the machine's name as burl's attribution spells it:
// BURL_HOSTNAME, else the hostname up to its first dot.
func HostName() string {
	if v := os.Getenv("BURL_HOSTNAME"); v != "" {
		return v
	}
	h, _ := os.Hostname()
	h, _, _ = strings.Cut(h, ".")
	return h
}

type jsonValue map[string]any

func value(v any) jsonValue {
	switch x := v.(type) {
	case string:
		return jsonValue{"stringValue": x}
	case int64:
		// OTLP/JSON quotes 64-bit integers (ADR-0044 §6).
		return jsonValue{"intValue": strconv.FormatInt(x, 10)} // rule:telint64
	case float64:
		return jsonValue{"doubleValue": x}
	case bool:
		return jsonValue{"boolValue": x}
	}
	return jsonValue{"stringValue": ""}
}

type jsonAttr struct {
	Key   string    `json:"key"`
	Value jsonValue `json:"value"`
}

func jsonAttrs(as []Attr) []jsonAttr {
	out := make([]jsonAttr, 0, len(as))
	for _, a := range as {
		out = append(out, jsonAttr{a.Key, value(a.Val)})
	}
	return out
}

type jsonSpan struct {
	TraceID      string         `json:"traceId"`
	SpanID       string         `json:"spanId"`
	ParentSpanID string         `json:"parentSpanId,omitempty"`
	Name         string         `json:"name"`
	Kind         int            `json:"kind"`
	Start        string         `json:"startTimeUnixNano"`
	End          string         `json:"endTimeUnixNano"`
	Attributes   []jsonAttr     `json:"attributes"`
	Status       map[string]int `json:"status"`
}

func nanos(t time.Time) string { return strconv.FormatInt(t.UnixNano(), 10) }

// Encode is the trace as one OTLP/JSON ExportTraceServiceRequest: hex ids,
// integer enums and quoted int64s (ADR-0044 §6). A span not yet ended ends
// at its start.
func Encode(t *Trace, resource []Attr) ([]byte, error) {
	var spans []jsonSpan
	for _, s := range t.Spans() {
		end := s.End
		if !s.ended {
			end = s.Start
		}
		js := jsonSpan{
			TraceID: hex.EncodeToString(t.ID[:]), SpanID: hex.EncodeToString(s.ID[:]),
			Name: s.Name, Kind: 1, // SPAN_KIND_INTERNAL
			Start: nanos(s.Start), End: nanos(end),
			Attributes: jsonAttrs(s.Attrs),
			Status:     map[string]int{"code": 1}, // STATUS_CODE_OK
		}
		if s.hasPrnt {
			js.ParentSpanID = hex.EncodeToString(s.Parent[:])
		}
		if s.Error {
			js.Status["code"] = 2 // STATUS_CODE_ERROR
		}
		spans = append(spans, js)
	}
	return json.Marshal(map[string]any{
		"resourceSpans": []any{map[string]any{
			"resource": map[string]any{"attributes": jsonAttrs(resource)},
			"scopeSpans": []any{map[string]any{
				"scope": map[string]any{"name": "burl-route"},
				"spans": spans,
			}},
		}},
	})
}
