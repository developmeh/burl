require "./spec_helper"
require "./support/export_peak"

# Plan 285 backlog (burl-support's break pass on BUG EXPORTIMG, read off
# source; measured on the box by burl-droid, 2026-11-20): `export_html`
# wrote each attachment as `File.write(path, store.open_bytes(a))`, and
# `#open_bytes` assembles a tier-2 file whole. Measured at 35f2edfb, peak
# RSS rose by 1,146,548 kB exporting a 1 GiB attachment, against 5,108 kB
# for a 2 MiB one. Attachments now go to their file a chunk at a time
# (`Attachments#copy_to`).
#
# The export runs in a child process; `spec/support/export_peak.cr` says
# why (PLAN 283, FLAKYPEAK2). Where a process cannot reset its own peak
# (not Linux) the example is pending rather than passing.

private HTML_STREAM_PROBE = "BURL_SPEC_HTML_STREAM_PROBE"

ExportPeak.probe(HTML_STREAM_PROBE) { |db, dir| db.export_html(dir) }

describe "an HTML export of a large attachment (plan 285 backlog)" do
  it "writes it a chunk at a time: peak memory stays far under the file's size, and the bytes match" do
    pending!("needs /proc/self/clear_refs (Linux)") unless ExportPeak.resettable?
    ExportPeak.measure(HTML_STREAM_PROBE).should be < ExportPeak::CEILING_KB
  end
end
