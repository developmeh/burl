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

  SQLITE_MAGIC = "SQLite format 3\0"

  record Descriptor, fd : String, target : String, notebook : Bool

  def self.open_fds : Array(Descriptor)
    Dir.children("/proc/self/fd").compact_map do |fd|
      target = File.readlink("/proc/self/fd/#{fd}") rescue next
      Descriptor.new(fd, target, notebook?("/proc/self/fd/#{fd}", target))
    end
  end

  # The targets of the notebooks open now that were not open as the same
  # descriptor before (plan 285, LEAKGUARD baseline). A descriptor is
  # subtracted by its number and its target together: subtracting by
  # target alone hid every further descriptor on a path the suite started
  # with. A baseline descriptor that has since gained a SQLite header (an
  # empty file, now a notebook) is the same pair and is not a leak.
  def self.new_notebooks(before : Array(Descriptor), after : Array(Descriptor)) : Array(String)
    held = before.map { |d| {d.fd, d.target} }
    after.select { |d| d.notebook && !held.includes?({d.fd, d.target}) }.map(&.target)
  end

  # The baseline's notebook descriptors gone by the end of the suite (plan
  # 285, LEAKGUARD-FDREUSE, burl-support's cheap fix). A baseline
  # descriptor closed mid-suite frees its number, and a leaked open of the
  # same path can take that number and look like the baseline in
  # `.new_notebooks`, which compares {descriptor, target} pairs. This
  # catches the closing when nothing reused the number. It cannot catch
  # the reuse itself: the pair is then the same in every way /proc shows,
  # and telling two open file descriptions apart needs `kcmp(2)`.
  def self.lost_notebooks(before : Array(Descriptor), after : Array(Descriptor)) : Array(String)
    now = after.map { |d| {d.fd, d.target} }
    before.select { |d| d.notebook && !now.includes?({d.fd, d.target}) }.map(&.target)
  end

  # A notebook is what SQLite makes of it, whatever the file is called
  # (plan 285, LEAKGUARD-NONBURL): a file that starts with SQLite's
  # header, a `-wal` or `-shm` file, or a file with one of those beside
  # it. A name ending `.burl` counts too: a notebook leaked before SQLite
  # wrote its first page is empty and has no sibling yet. The descriptor's own `/proc` path is read, not `target`, because
  # a descriptor in a deleted test directory has no name to open.
  def self.notebook?(via : String, target : String) : Bool
    name = target.chomp(" (deleted)")
    return true if name.ends_with?("-wal") || name.ends_with?("-shm") || name.ends_with?(".burl")
    return false unless File.info(via).file?
    return true if File.exists?("#{name}-wal") || File.exists?("#{name}-shm")
    File.open(via) { |io| io.read_string(SQLITE_MAGIC.bytesize) == SQLITE_MAGIC }
  rescue
    false
  end

  def self.temp_entries : Array(String)
    Dir.children(Dir.tempdir)
  end

  # The suite's own temp dir (plan 281, FLAKY TMPGUARD). The guard used
  # to count the shared `Dir.tempdir`, so any other process's entry made
  # during the run failed it: 1 of 60 local runs went red on
  # `nix-2943199-3238049994`, another program's nix temp dir. Pointing
  # TMPDIR at a fresh directory, before any example runs, gives the
  # suite (and everything it starts, which inherits TMPDIR) a dir nobody
  # else writes to, so an entry in it is the suite's. The nix check's
  # sandbox already had a private TMPDIR; this makes a local run match.
  def self.own_temp!(outer : String = Dir.tempdir) : String
    dir = File.join(outer, "burl-ui-spec-#{Process.pid}-#{Random::Secure.hex(4)}")
    Dir.mkdir(dir, 0o700)
    ENV["TMPDIR"] = dir
    dir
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

leak_guard_fds = [] of LeakGuard::Descriptor
leak_guard_temp = [] of String
# At load, so every spec file's own top-level code and every example sees it.
leak_guard_own_temp = LeakGuard.own_temp!

Spec.before_suite do
  # The first `Burl::Notes` or `Blocks` in a process creates this machine's
  # `device_id` under `$XDG_CONFIG_HOME`, or `$HOME/.config` (backend's
  # device_id.cr), which is `/build/.config` inside the builder's sandbox.
  # The full suite has made it before this hook runs, so it never showed;
  # a single-file run made it in its first example and ended red (plan 285,
  # LEAKGUARD-SINGLEFILE). It is made here so the baseline already holds it.
  Burl::DeviceId.current
  leak_guard_fds = LeakGuard.open_fds
  leak_guard_temp = LeakGuard.temp_entries
end

Spec.after_suite do
  fds = LeakGuard.open_fds
  notebooks = LeakGuard.new_notebooks(leak_guard_fds, fds)
  lost = LeakGuard.lost_notebooks(leak_guard_fds, fds)
  others = fds.count { |d| !d.notebook } - leak_guard_fds.count { |d| !d.notebook }
  left = LeakGuard.temp_entries - leak_guard_temp
  STDERR.puts "leak guard: #{leak_guard_fds.size} descriptors open before the suite, #{fds.size} after " \
              "(#{notebooks.size} more on a notebook, #{others} more elsewhere); #{left.size} new in #{Dir.tempdir}"
  unless notebooks.empty?
    LeakGuard.fail!("#{notebooks.size} notebook descriptors are still open:\n#{notebooks.tally.map { |t, n| "#{n} x #{t}" }.join("\n")}")
  end
  unless lost.empty?
    LeakGuard.fail!("#{lost.size} notebook descriptors open before the suite are gone after it, so a " \
                    "leaked open of the same path could have taken the number and hidden (LEAKGUARD-FDREUSE):\n#{lost.join("\n")}")
  end
  if others > LeakGuard::OTHER_SLACK
    LeakGuard.fail!("#{others} more descriptors are open than before the suite (#{LeakGuard::OTHER_SLACK} allowed)")
  end
  if left.empty?
    # Nothing left: the dir goes too. A dir with entries stays, for the
    # failure below to point at.
    Dir.delete(leak_guard_own_temp) rescue nil
  else
    LeakGuard.fail!("#{left.size} entries left in #{Dir.tempdir}:\n#{left.sort.join("\n")}")
  end
end
