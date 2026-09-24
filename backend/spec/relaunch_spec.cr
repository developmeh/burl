require "./spec_helper"

# #563's handover. The parts that can be asserted in-process; the swap
# itself is a `Process.exec` and is verified live -- see the commit that
# introduced this file for the transcript, and `Relaunch.exec!` for why
# stdout must stay silent across it.
describe Burl::Relaunch do
  describe ".superseding_build" do
    it "declines once a process has already been handed over" do
      # The second belt on the loop guard. Without it, a launch path
      # that keeps resolving elsewhere -- a symlink flipping underneath
      # the swap -- would exec for ever.
      ENV[Burl::Relaunch::ENV_GUARD] = "1"
      begin
        Burl::Relaunch.superseding_build.should be_nil
      ensure
        ENV.delete(Burl::Relaunch::ENV_GUARD)
      end
    end

    it "declines when the launch path IS the running program" do
      # The ordinary launch, and the one that must cost nothing. A spec
      # binary is started by its own path, so `argv[0]` and
      # `/proc/self/exe` resolve to the same file -- which is exactly
      # the shape of `burl-mcp` started directly from the store.
      Burl::Relaunch.superseding_build.should be_nil
    end
  end

  describe ".launch_path" do
    it "resolves argv[0] through symlinks" do
      # The whole trick: it is the *launcher's* path that moves on an
      # upgrade, and resolving it is how a process learns it has been
      # superseded. `/proc/self/exe` cannot answer this -- it can only
      # ever point at the program already running.
      resolved = Burl::Relaunch.launch_path
      resolved.should_not be_nil
      File.exists?(resolved.not_nil!).should be_true
      # Resolved, not merely copied: a path with a symlink in it comes
      # back with the symlink gone.
      resolved.not_nil!.should eq(File.realpath(resolved.not_nil!))
    end
  end
end
