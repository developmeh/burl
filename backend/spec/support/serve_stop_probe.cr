# A process that stops the way `burl-backend serve` stops (plan 411
# SERVESTOP-SPANS), for `spec/serve_stop_spans_spec.cr`.
#
# It installs its tracer with `Burl::Trace.start_cli`, as `backend.cr`
# does, emits one span, prints "ready", and waits. SIGINT ends it the way
# serve's own trap does (`cli.cr`): `exit 0` from inside the trap, without
# returning to the entry point. The spec's stub collector must still
# receive the span, though the process ends long before the exporter's
# own batch tick.
#
# Built as a subprocess because the property is about a real process's
# exit: in the spec's own process an `at_exit` would run at the end of the
# whole suite, and `exit` would end it.
require "../../src/burl"

Burl::Trace.start_cli("burl-serve-stop-probe", "spec")
Burl::Trace.tracer.span("burl.spec.stop_probe", Burl::OTel::Attributes{"burl.spec.probe" => "stop"}) { }
Signal::INT.trap { exit 0 }
STDOUT.puts "ready"
STDOUT.flush
sleep
