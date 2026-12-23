# Compiled into each suite's spec run by its check (nix/spec-cap.nix), and
# idle unless SPEC_CAP_WATCH names the watcher: starts it on this process,
# and writes the example about to run where the watcher reads it
# (nix/spec-cap-watch.sh). The watcher is a process of its own, since an
# example that never ends may never let another fiber run.
require "spec"

if watcher = ENV["SPEC_CAP_WATCH"]?
  now = File.tempname("spec-cap")
  File.write(now, "0\tnone yet\n")
  Process.new("bash", [watcher, Process.pid.to_s, now],
    output: Process::Redirect::Inherit, error: Process::Redirect::Inherit)
  count = 0
  Spec.around_each do |procsy|
    example = procsy.example
    File.write(now, "#{count += 1}\t#{example.file}:#{example.line} # #{example.description}\n")
    procsy.run
  end
end
