require "./spec_helper"

# WLOG-4 (plan 2320, ADR-0070 section 4): burl-ui replays the write log
# at exactly its two opens that mean to write the home file, at start
# and on a notebook switch, and nowhere else (coordinator, 2026-12-07);
# and since WLOG-9 when it picks up another process's commit to that
# file, so an older window's kept changes appear while both are open.
# Copies, exports, readers and the other files it opens never replay.
# backend/spec/write_log_replay_spec.cr holds the backend to the same
# rule.
describe "where burl-ui replays the write log (WLOG-4)" do
  it "is its start, its notebook switch and its pickup of an outside commit, and nowhere else" do
    src = File.expand_path("../src", __DIR__)
    callers = [] of String
    Dir.glob("#{src}/**/*.cr").each do |file|
      File.each_line(file) do |line|
        callers << file.sub("#{src}/", "") if line.includes?("WriteLog.replay!(") && !line.strip.starts_with?("#")
      end
    end
    callers.sort.should eq(["burl_ui/app.cr", "burl_ui/app.cr", "ui.cr"])
  end
end
