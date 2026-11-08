# The suite fails when it ends holding more than it started with: a
# notebook descriptor still open, other descriptors past a small slack,
# or a file left in the temp dir. A switch (`App#open_database!`,
# `#save_as!`, `#new_database!`) closes the fixture's database and puts
# a new connection in `app.db`, which only the example can close. Left
# open, each one holds a SQLite lock and three files in a deleted test
# directory for the rest of the run (plan 285, UISPEC-FDLEAK: 14
# examples held 55 descriptors on 2026-11-07).
module LeakGuard
  # A descriptor the run keeps for good, such as a font or a log, may
  # add this many before the guard calls it a leak.
  OTHER_SLACK = 8

  def self.open_fds : Array(String)
    Dir.children("/proc/self/fd").compact_map do |fd|
      File.readlink("/proc/self/fd/#{fd}") rescue nil
    end
  end

  def self.notebook?(target : String) : Bool
    target.includes?(".burl")
  end

  def self.temp_entries : Array(String)
    Dir.children(Dir.tempdir)
  end

  # `Spec.cli.root_context.report` is `:nodoc:` in Crystal 1.21.0, the
  # version this was tested on, and has no public counterpart: it puts
  # the leak in the summary as a named failure and makes the run exit 1.
  # A Crystal that drops it fails to compile here.
  def self.fail!(message : String) : Nil
    ex = Spec::AssertionFailed.new(message, __FILE__, __LINE__)
    Spec.cli.root_context.report(:fail, "the ui suite leaves nothing open or behind", __FILE__, __LINE__, nil, ex)
  end
end

leak_guard_fds = [] of String
leak_guard_temp = [] of String

Spec.before_suite do
  leak_guard_fds = LeakGuard.open_fds
  leak_guard_temp = LeakGuard.temp_entries
end

Spec.after_suite do
  fds = LeakGuard.open_fds
  notebooks = fds.select { |t| LeakGuard.notebook?(t) } - leak_guard_fds.select { |t| LeakGuard.notebook?(t) }
  others = fds.count { |t| !LeakGuard.notebook?(t) } - leak_guard_fds.count { |t| !LeakGuard.notebook?(t) }
  left = LeakGuard.temp_entries - leak_guard_temp
  STDERR.puts "leak guard: #{leak_guard_fds.size} descriptors open before the suite, #{fds.size} after " \
              "(#{notebooks.size} more on a notebook, #{others} more elsewhere); #{left.size} new in #{Dir.tempdir}"
  unless notebooks.empty?
    LeakGuard.fail!("#{notebooks.size} notebook descriptors are still open:\n#{notebooks.tally.map { |t, n| "#{n} x #{t}" }.join("\n")}")
  end
  if others > LeakGuard::OTHER_SLACK
    LeakGuard.fail!("#{others} more descriptors are open than before the suite (#{LeakGuard::OTHER_SLACK} allowed)")
  end
  unless left.empty?
    LeakGuard.fail!("#{left.size} entries left in #{Dir.tempdir}:\n#{left.sort.join("\n")}")
  end
end
