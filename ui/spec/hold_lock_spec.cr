require "./spec_helper"
require "../src/burl_ui/hold_lock"

# The render harness's lock holder (Open 360), and the program it stands
# in for (plan 2623 slice 3): `external/<name>.hold` may add `as:<name>`,
# so a scenario photographs the footer naming a known holder, read through
# the real lock list, while the lock is held in burl-ui's own process.
describe Burl::UI::HoldLock do
  it "reads a frame or never, with or without the program it stands in for" do
    {
      "frame:8"             => {8, nil},
      "frame:8 as:burl-mcp" => {8, "burl-mcp"},
      "never as:sqlite3"    => {nil, "sqlite3"},
      "never"               => {nil, nil},
    }.each do |value, (frame, comm)|
      ENV[Burl::UI::HoldLock::ENV_VAR] = value
      begin
        hold = Burl::UI::HoldLock.from_env.not_nil!
        {hold.release_frame, hold.stands_in_for}.should eq({frame, comm})
      ensure
        ENV.delete(Burl::UI::HoldLock::ENV_VAR)
      end
    end
  end

  it "raises on a malformed value rather than holding nothing" do
    ["frame:8 as:", "frame:8 by:burl-mcp", "as:burl-mcp", "frame:x as:burl-mcp"].each do |value|
      ENV[Burl::UI::HoldLock::ENV_VAR] = value
      begin
        expect_raises(ArgumentError) { Burl::UI::HoldLock.from_env }
      ensure
        ENV.delete(Burl::UI::HoldLock::ENV_VAR)
      end
    end
  end

  {% if flag?(:linux) %}
    # Predicted: held as burl-mcp, the lock list names burl-mcp; given
    # back, nobody. The control: held as nothing, the spec binary is not
    # a program burl knows.
    it "is named as the program it stands in for while it holds the lock, and not after" do
      with_test_dir do |dir|
        path = File.join(dir, "n.burl")
        Burl::Database.create(path).close
        db = Burl::Database.open(path)
        begin
          hold = Burl::UI::HoldLock.new(nil, "burl-mcp")
          hold.hold!(path)
          begin
            Burl::LockHolder.name_of(path).should eq("burl-mcp")
          ensure
            hold.release!
          end
          Burl::LockHolder.name_of(path).should be_nil
          plain = Burl::UI::HoldLock.new(nil)
          plain.hold!(path)
          begin
            Burl::LockHolder.pid_of(path).should eq(Process.pid)
            Burl::LockHolder.name_of(path).should be_nil
          ensure
            plain.release!
          end
        ensure
          db.close
        end
      end
    end
  {% end %}
end
