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

  # The example running now, and by notebook file name the example that
  # left that notebook's -wal or -shm behind. `still_open` holds the ones
  # where a descriptor was open on it too: a notebook moved or replaced
  # leaves both files with nothing holding them.
  class_property running = "outside any example"
  class_getter left_by = {} of String => String
  class_getter still_open = {} of String => String

  # Called once `path`'s notebook is closed and deleted. A -wal or -shm still
  # there is another connection's, a background read's for one, and it
  # outlives the example (LEAKGUARD-LATE-READER). Nothing is removed here:
  # the files are what fails the suite.
  def self.deleted(path : String) : Nil
    return unless {"-wal", "-shm"}.any? { |suffix| File.exists?("#{path}#{suffix}") }
    left_by[File.basename(path)] = running
    held = open_fds.any? { |d| d.target.includes?(File.basename(path)) }
    still_open[File.basename(path)] = running if held
  end

  # The examples that ended with a notebook held open, as a list to print,
  # whether or not its files are still there at the end; nil when there is
  # none.
  def self.report(by : Hash(String, String) = still_open) : String?
    examples = by.values.uniq!.sort!
    return if examples.empty?
    "leak guard: #{examples.size} examples ended with their notebook still open elsewhere " \
    "(listed, not failed):\n  #{examples.join("\n  ")}"
  end

  # `left`, sorted, each file of a recorded notebook with its example.
  def self.named(left : Array(String), by : Hash(String, String) = left_by) : Array(String)
    left.sort.map do |entry|
      name = File.basename(entry)
      owner = by.find { |notebook, _| name.starts_with?(notebook) }
      owner ? "#{entry} (left by #{owner[1]})" : entry
    end
  end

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

  # Every path in the suite's own dir (`SuiteDirs`), at any depth and dot
  # files included, relative to it, so a file left in `home/.config/burl`
  # is named as such (plan 285, LEAKGUARD-CONFIGBLIND: the guard used to
  # list the top level only, and `~` was not in it at all). A lock file is
  # not counted: one outlives its notebook by design (`Database#lock_path`)
  # and every save makes one, in the run's cache and its account home. A
  # leftover socket beside them still is.
  def self.temp_entries(dir : String = Dir.tempdir) : Array(String)
    found = [] of String
    walk(dir, "", found)
    found
  end

  private def self.walk(dir : String, prefix : String, found : Array(String)) : Nil
    Dir.each_child(dir) do |name|
      relative = prefix.empty? ? name : File.join(prefix, name)
      path = File.join(dir, name)
      next if name.ends_with?(".lock") && File.basename(dir) == "locks"
      found << relative
      walk(path, relative, found) if File.info?(path, follow_symlinks: false).try(&.directory?)
    end
  rescue File::Error
    # A directory another example is removing as this walks is not a leak.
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
# Made by spec_helper.cr through `SuiteDirs`, before anything makes a file.
leak_guard_own_temp = SUITE_DIR

Spec.around_each do |procsy|
  example = procsy.example
  LeakGuard.running = "#{example.file}:#{example.line} #{example.description}"
  procsy.run
end

Spec.before_suite do
  # The first `Burl::Notes` or `Blocks` in a process creates this machine's
  # `device_id` under `$XDG_CONFIG_HOME`, or `$HOME/.config` (backend's
  # device_id.cr), which is the suite's own `home/.config` (`SuiteDirs`).
  # The full suite has made it before this hook runs, so it never showed;
  # a single-file run made it in its first example and ended red (plan 285,
  # LEAKGUARD-SINGLEFILE). It is made here so the baseline already holds it.
  Burl::DeviceId.current
  # The same for the two lock directories every save makes, in the run's
  # cache and its account home (plan 284): infrastructure the suite makes
  # on purpose, never a leak. Its lock files are not counted at all
  # (`.temp_entries`); the directories are made here so the baseline
  # holds them, which a single-file run's first save otherwise reported.
  Dir.mkdir_p(Burl::Database.lock_dir)
  Burl::Database.account_lock_dir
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
  LeakGuard.report.try { |list| STDERR.puts list }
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
    # Nothing new: the dir goes, its baseline (the home, the run.s cache and
    # account home) with it. A dir with something new stays, for the
    # failure below to point at.
    FileUtils.rm_rf(leak_guard_own_temp)
  else
    LeakGuard.fail!("#{left.size} entries left in #{Dir.tempdir}:\n#{LeakGuard.named(left).join("\n")}")
  end
end
