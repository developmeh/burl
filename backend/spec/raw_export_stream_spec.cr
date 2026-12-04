require "./spec_helper"
require "./support/export_peak"

# Plan 285 backlog, the raw export's half (burl-coordinator, 2026-11-20):
# File > Export (`#export_markdown`, `RawExport.write`) wrote each
# attachment from `store.open_bytes(a)`, which assembles a tier-2 file
# whole, as the HTML export did (html_export_stream_spec.cr has its
# measurement). It now goes through `Attachments#copy_to` too.
#
# The export runs in a child process; `spec/support/export_peak.cr` says
# why (PLAN 283, FLAKYPEAK). Where a process cannot reset its own peak
# (not Linux) the example is pending rather than passing.

private RAW_STREAM_PROBE = "BURL_SPEC_RAW_STREAM_PROBE"

ExportPeak.probe(RAW_STREAM_PROBE) { |db, dir| db.export_markdown(dir) }

describe "a raw File > Export of a large attachment (plan 285 backlog)" do
  it "writes it a chunk at a time: peak memory stays far under the file's size, and the bytes match" do
    pending!("needs /proc/self/clear_refs (Linux)") unless ExportPeak.resettable?
    ExportPeak.measure(RAW_STREAM_PROBE).should be < ExportPeak::CEILING_KB
  end
end
