require "./spec_helper"
require "../src/burl/cli"

# Plan 430 RECIPE-TIMERS T1 (REVIEW 2188): `burl-backend recipes timer`,
# the timer that runs scheduled recipes while burl is closed. Each example
# says what was predicted. No example talks to the machine's systemd,
# launchd or notifier: the service and the desktop are fakes, and the
# config and state folders are the example's own.

private record TimerRun, status : Int32, stdout : String, stderr : String

private def timer_cli(argv : Array(String)) : TimerRun
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, stdout, stderr)
  TimerRun.new(status, stdout.to_s, stderr.to_s)
end

# Records what it was asked, and installs or refuses as told.
private class FakeService < Burl::RecipeTimer::Service
  getter installs = [] of {String, Hash(String, String)}
  getter program : String? = nil
  getter removes = 0
  property refuse : String? = nil
  @installed = false

  def describe : String
    "fake timer"
  end

  def installed? : Bool
    @installed
  end

  def install!(program : String, environment : Hash(String, String)) : Nil
    if why = refuse
      raise Burl::RecipeTimer::CannotInstall.new(why)
    end
    @installs << {program, environment}
    @program = program
    @installed = true
  end

  def remove! : Nil
    @removes += 1
    @installed = false
    @program = nil
  end
end

# The shortest writable base, as `instance_spec.cr` picks one: the socket
# burl-ui answers on sits under `XDG_CACHE_HOME`, an `AF_UNIX` path is
# capped at 107 bytes, and this repo's `TMPDIR` under a nix-shell is
# longer than that on its own. Under it, every check would meet the
# too-long guard instead of the socket.
private def short_base : String
  ["/tmp", "/var/tmp", Dir.tempdir].each do |base|
    return base if Dir.exists?(base) && File::Info.writable?(base) && base.bytesize <= 20
  end
  raise "no writable base under 20 bytes for a unix socket; this environment cannot host these examples"
end

# A config, state and cache folder of the example's own, a fresh device
# id read from it, a fake service and a desktop that keeps what it was
# shown.
private def with_timer_home(&)
  config, state = File.tempname("rtc"), File.tempname("rts")
  cache = File.join(short_base, "rt#{Random::Secure.hex(6)}")
  Dir.mkdir_p(config)
  Dir.mkdir_p(state)
  Dir.mkdir_p(cache)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["XDG_STATE_HOME"]?, ENV["XDG_CACHE_HOME"]?, ENV["BURL_RECIPE_TIMER_PROGRAM"]?}
  # The spec binary is no burl install, so the program is named for it.
  ENV["BURL_RECIPE_TIMER_PROGRAM"] = "/opt/burl/bin/burl-backend"
  ENV["XDG_CONFIG_HOME"] = config
  ENV["XDG_STATE_HOME"] = state
  ENV["XDG_CACHE_HOME"] = cache
  Burl::DeviceId.reset!
  service = FakeService.new
  shown = [] of String
  Burl::RecipeTimer.service_override = service
  Burl::RecipeTimer.desktop_override = ->(text : String) { shown << text; "shown" }
  begin
    yield service, shown
  ensure
    Burl::RecipeTimer.service_override = nil
    Burl::RecipeTimer.desktop_override = nil
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0]) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["XDG_STATE_HOME"] = saved[1]) : ENV.delete("XDG_STATE_HOME")
    saved[2] ? (ENV["XDG_CACHE_HOME"] = saved[2]) : ENV.delete("XDG_CACHE_HOME")
    saved[3] ? (ENV["BURL_RECIPE_TIMER_PROGRAM"] = saved[3]) : ENV.delete("BURL_RECIPE_TIMER_PROGRAM")
    FileUtils.rm_rf(cache)
    Burl::DeviceId.reset!
    FileUtils.rm_rf(config)
    FileUtils.rm_rf(state)
  end
end

# A notebook with one recipe, `Tidy`, scheduled every day at 07:00 and
# accepted on this machine, and the note it archives.
private def timer_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]", format: "recipe")
    notes.create(nil, "Inbox")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
    db.save
    db.close
    yield path
  end
end

private def stamp_version(path : String, version : Int32) : Nil
  DB.open("sqlite3://#{path}") { |raw| raw.exec "PRAGMA user_version = #{version}" }
end

private def run_rows(path : String) : Array({String, String})
  DB.open("sqlite3://#{path}?mode=ro") do |raw|
    raw.query_all("SELECT outcome, detail FROM recipe_runs ORDER BY scheduled_for", as: {String, String})
  end
end

private def last_check(path : String) : Burl::RecipeTimer::Checks::Entry
  Burl::RecipeTimer::Checks.read[File.expand_path(path)]
end

describe "burl-backend recipes timer on, off and status" do
  # Predicted: `on` installs the timer once with the XDG folders it runs
  # under and lists the notebook; `status` prints it as on, not checked
  # yet, and names the timer; `off` takes it off the list, removes the
  # timer with it, and the list file goes.
  it "turns a notebook on and off, and the timer with the last one" do
    with_timer_home do |service, _|
      timer_notebook do |path|
        on = timer_cli(["recipes", "timer", "on", path])
        {on.status, on.stdout}.should eq({0, "Recipes in #{File.basename(path)} now run while burl is closed.\n"})
        service.installs.size.should eq(1)
        service.installs[0][1]["XDG_CONFIG_HOME"].should eq(ENV["XDG_CONFIG_HOME"])
        Burl::RecipeTimer::List.read.should eq([File.expand_path(path)])
        status = timer_cli(["recipes", "timer", "status"])
        status.stdout.lines.should eq(["#{Burl::RecipeTimer.display(File.expand_path(path))}    on    not checked yet", "timer: fake timer"])
        off = timer_cli(["recipes", "timer", "off", path])
        {off.status, off.stdout}.should eq({0, "Recipes in #{File.basename(path)} run only while burl is open.\n"})
        service.removes.should eq(1)
        File.exists?(Burl::RecipeTimer::List.path).should be_false
        timer_cli(["recipes", "timer", "status"]).stdout.should eq("timer: not installed\n")
      end
    end
  end

  it "shows only the notebook it is asked about" do
    with_timer_home do |_, _|
      timer_notebook do |first|
        timer_notebook do |second|
          timer_cli(["recipes", "timer", "on", first]).status.should eq(0)
          timer_cli(["recipes", "timer", "on", second]).status.should eq(0)
          timer_cli(["recipes", "timer", "status", first]).stdout.lines.should eq(
            ["#{Burl::RecipeTimer.display(File.expand_path(first))}    on    not checked yet", "timer: fake timer"])
        end
      end
    end
  end

  # Predicted: two notebooks on; turning one off keeps the timer.
  it "keeps the timer while another notebook is on" do
    with_timer_home do |service, _|
      timer_notebook do |first|
        timer_notebook do |second|
          timer_cli(["recipes", "timer", "on", first]).status.should eq(0)
          timer_cli(["recipes", "timer", "on", second]).status.should eq(0)
          timer_cli(["recipes", "timer", "off", first]).status.should eq(0)
          service.removes.should eq(0)
          Burl::RecipeTimer::List.read.should eq([File.expand_path(second)])
        end
      end
    end
  end

  # Predicted: a computer that won't take the timer gets the footer's
  # sentence on stderr, exit 1, and the notebook is not listed.
  it "says why it can't, and lists nothing" do
    with_timer_home do |service, _|
      timer_notebook do |path|
        service.refuse = "this computer has no systemd user session"
        on = timer_cli(["recipes", "timer", "on", path])
        {on.status, on.stderr}.should eq({1, "Can't run recipes when closed: this computer has no systemd user session.\n"})
        Burl::RecipeTimer::List.read.should be_empty
      end
    end
  end
end

describe "burl-backend recipes timer run" do
  # Predicted: at 07:00 the recipe runs and its row is marked as made
  # while burl was closed; the check is kept as `ran Tidy`; at 07:05 the
  # same occurrence is recorded and nothing more is written.
  it "runs a due recipe and marks the run as made while burl was closed" do
    with_timer_home do |_, shown|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path])
        ran = timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"])
        ran.status.should eq(0)
        ran.stdout.should end_with("  ran Tidy\n")
        rows = run_rows(path)
        rows.map(&.[0]).should eq(["ran"])
        JSON.parse(rows[0][1])["while_closed"].should eq(true)
        last_check(path).outcome.should eq("ran")
        timer_cli(["recipes", "timer", "status"]).stdout.should contain("last check 2099-01-05 07:00: ran Tidy")
        before = File.read(path)
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:05"]).stdout.should end_with("  nothing due\n")
        File.read(path).should eq(before)
        shown.should be_empty
      end
    end
  end

  # Predicted: with nothing due the notebook is only read, by the timer and
  # by `run-due` alike: same bytes, same modification time, and neither
  # asks for the write lock, so another burl holding it doesn't make them
  # wait or fail. Before T1, `run-due` opened the notebook for writing and
  # saved it every time, and under a held lock failed after 5 s.
  it "writes nothing when nothing is due" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path])
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"])
        before, modified = File.read(path), File.info(path).modification_time
        sleep 20.milliseconds
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T08:00"]).stdout.should end_with("  nothing due\n")
        timer_cli(["recipes", "run-due", path, "--now=2099-01-05T08:00"]).stdout.should eq("nothing is due\n")
        File.read(path).should eq(before)
        File.info(path).modification_time.should eq(modified)
        holder = DB.connect("sqlite3://#{path}")
        begin
          holder.exec "BEGIN IMMEDIATE"
          held = timer_cli(["recipes", "run-due", path, "--now=2099-01-05T08:00"])
          {held.status, held.stdout}.should eq({0, "nothing is due\n"})
          timer_cli(["recipes", "timer", "run", "--now=2099-01-05T08:00"]).stdout.should end_with("  nothing due\n")
        ensure
          holder.exec "ROLLBACK" rescue nil
          holder.close
        end
      end
    end
  end

  # Predicted: an older notebook and a newer one are each left
  # byte-identical with their format unchanged, kept as not run with the
  # reason, and notified once; the next check notifies nothing more.
  it "never writes an older or a newer notebook, and notifies once" do
    with_timer_home do |_, shown|
      timer_notebook do |older|
        timer_notebook do |newer|
          stamp_version(older, Burl::Migrate::CURRENT_VERSION - 1)
          stamp_version(newer, Burl::Migrate::CURRENT_VERSION + 1)
          timer_cli(["recipes", "timer", "on", older])
          timer_cli(["recipes", "timer", "on", newer])
          bytes = {File.read(older), File.read(newer)}
          run = timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"])
          run.stdout.lines.map { |line| line.split("  ", 2)[1] }.should eq(
            ["not run, older format; run burl-backend upgrade", "not run, newer format; update burl"])
          {File.read(older), File.read(newer)}.should eq(bytes)
          Burl::Migrate.stamped_version(older).should eq(Burl::Migrate::CURRENT_VERSION - 1)
          Burl::Migrate.stamped_version(newer).should eq(Burl::Migrate::CURRENT_VERSION + 1)
          {last_check(older).reason, last_check(newer).reason}.should eq({"older", "newer"})
          shown.should eq([
            "Recipes in #{File.basename(older)} didn't run: the notebook is an older format. Run burl-backend upgrade on it once.",
            "Recipes in #{File.basename(newer)} didn't run: the notebook is a newer format. Update burl.",
          ])
          timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:05"])
          shown.size.should eq(2)
        end
      end
    end
  end

  # Predicted: a notebook that went away is kept as missing and stays on
  # the list, so it runs again when it comes back.
  it "keeps a missing notebook on the list" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path])
        File.rename(path, "#{path}.away")
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"]).stdout.should end_with("  not run, burl couldn't find it\n")
        Burl::RecipeTimer::List.read.should eq([File.expand_path(path)])
        File.rename("#{path}.away", path)
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:01"]).stdout.should end_with("  ran Tidy\n")
      end
    end
  end

  # Predicted: while a burl answers for the notebook on its socket, the
  # timer skips it and writes nothing; the occurrence is still due. Once
  # the socket closes, the timer runs it. The presence half is the same
  # notebook, so the skip is the socket and not the notebook.
  it "skips a notebook burl has open on this computer" do
    with_timer_home do |_, shown|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path])
        listener = Burl::Instance.listen(path).not_nil!
        begin
          before = File.read(path)
          timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"]).stdout.should end_with("  open in burl, so burl runs it\n")
          File.read(path).should eq(before)
        ensure
          listener.close
        end
        timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:01"]).stdout.should end_with("  ran Tidy\n")
        shown.should be_empty
      end
    end
  end

  # Predicted: while another connection holds the write lock, the run is
  # given up as busy (after the 5 s busy timeout), nothing is recorded,
  # and the next check runs it.
  it "gives up on a busy notebook and leaves the occurrence due" do
    with_short_busy_timeout do
      with_timer_home do |_, _|
        timer_notebook do |path|
          timer_cli(["recipes", "timer", "on", path])
          holder = DB.connect("sqlite3://#{path}")
          begin
            holder.exec "BEGIN IMMEDIATE"
            timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"]).stdout.should end_with("  not run, busy; tries again in 5 minutes\n")
            last_check(path).due.should eq(1)
          ensure
            holder.exec "ROLLBACK" rescue nil
            holder.close
          end
          run_rows(path).should be_empty
          timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:01"]).stdout.should end_with("  ran Tidy\n")
        end
      end
    end
  end

  # Predicted: one span per notebook per check, naming the outcome, the
  # reason and how many occurrences were due, under one span for the run.
  it "reports each check as a span" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path])
        collected = [] of Burl::OTel::Span
        sink = ->(span : Burl::OTel::Span) { collected << span; nil }
        Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) do
          timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"])
        end
        checks = collected.select { |span| span.name == "burl.recipes.timer.check" }
        checks.size.should eq(1)
        attributes = checks[0].attributes
        {attributes["burl.recipes.timer.outcome"]?, attributes["burl.recipes.timer.due"]?, attributes["burl.recipes.timer.ran"]?}.should eq({"ran", 1_i64, 1_i64})
        collected.count { |span| span.name == "burl.recipes.timer.run" }.should eq(1)
      end
    end
  end
end

describe Burl::RecipeTimer::Notice do
  # Predicted: a standing reason notifies once; a good check clears it; the
  # same reason again within the hour is held; after the hour it notifies.
  it "notifies a reason once, and again only after it clears and an hour passes" do
    busy = Burl::RecipeTimer::Result.new("not_run", "busy")
    good = Burl::RecipeTimer::Result.new("nothing", due: 0)
    t0 = Time.utc(2099, 1, 5, 7, 0)
    entry = ->(previous : Burl::RecipeTimer::Checks::Entry?, result : Burl::RecipeTimer::Result, at : Time) do
      fresh = Burl::RecipeTimer::Checks::Entry.new(at.to_s, result.outcome, result.reason)
      texts, held = Burl::RecipeTimer::Notice.decide("n.burl", result, fresh, previous, at)
      {fresh, texts.size, held}
    end
    first, sent, _ = entry.call(nil, busy, t0)
    sent.should eq(1)
    second, sent, held = entry.call(first, busy, t0 + 5.minutes)
    {sent, held}.should eq({0, "already notified, not cleared since"})
    cleared, sent, _ = entry.call(second, good, t0 + 10.minutes)
    sent.should eq(0)
    again, sent, held = entry.call(cleared, busy, t0 + 15.minutes)
    {sent, held}.should eq({0, "notified within 60 minutes"})
    _, sent, _ = entry.call(again, busy, t0 + 61.minutes)
    sent.should eq(1)
  end
end

describe Burl::RecipeTimer::Systemd do
  # Predicted: install writes both units, naming the program by the path it
  # was given and guarding on it, every 5 minutes, persistent across
  # sleep, then reloads and starts the timer; remove stops it and deletes
  # both. A computer with no user session gets nothing written.
  it "writes, starts and removes its two units" do
    dir = File.tempname("units")
    asked = [] of String
    ok = Burl::RecipeTimer::Runner.new { |command, args| asked << ([command] + args).join(" "); {0, ""} }
    systemd = Burl::RecipeTimer::Systemd.new(ok, dir)
    systemd.install!("/home/me/.nix-profile/bin/burl-backend", {"XDG_CONFIG_HOME" => "/home/me/cfg"})
    service = File.read(File.join(dir, "burl-recipes.service"))
    service.should contain("ConditionPathExists=/home/me/.nix-profile/bin/burl-backend\n")
    service.should contain(%(ExecStart="/home/me/.nix-profile/bin/burl-backend" recipes timer run\n))
    service.should contain(%(Environment="XDG_CONFIG_HOME=/home/me/cfg"\n))
    timer = File.read(File.join(dir, "burl-recipes.timer"))
    timer.should contain("OnCalendar=*:0/5\n")
    timer.should contain("Persistent=true\n")
    asked.should eq(["systemctl --user show-environment", "systemctl --user daemon-reload",
                     "systemctl --user enable --now burl-recipes.timer"])
    systemd.installed?.should be_true
    systemd.remove!
    systemd.installed?.should be_false
    File.exists?(File.join(dir, "burl-recipes.service")).should be_false

    no_session = Burl::RecipeTimer::Runner.new { |_, _| {1, "Failed to connect to bus"} }
    expect_raises(Burl::RecipeTimer::CannotInstall, "this computer has no systemd user session") do
      Burl::RecipeTimer::Systemd.new(no_session, dir).install!("/x/burl-backend", {} of String => String)
    end
    Dir.children(dir).should be_empty
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

describe Burl::RecipeTimer::Launchd do
  # Predicted: install writes the plist, boots out a stale agent and
  # bootstraps the new one in this user's gui domain; a launchctl that
  # won't load it leaves no plist and says so; remove boots it out and
  # deletes the plist.
  it "loads, refuses and removes its agent" do
    dir = File.tempname("agents")
    asked = [] of String
    ok = Burl::RecipeTimer::Runner.new { |command, args| asked << ([command] + args).join(" "); {0, ""} }
    launchd = Burl::RecipeTimer::Launchd.new(ok, dir, "501")
    launchd.install!("/x/burl-backend", {} of String => String)
    plist = File.join(dir, "org.burl.recipes.plist")
    asked.should eq(["launchctl bootout gui/501/org.burl.recipes", "launchctl bootstrap gui/501 #{plist}"])
    launchd.installed?.should be_true
    launchd.remove!
    File.exists?(plist).should be_false

    refuses = Burl::RecipeTimer::Runner.new { |_, args| {args[0] == "bootstrap" ? 5 : 0, ""} }
    expect_raises(Burl::RecipeTimer::CannotInstall, "macOS wouldn't load the timer") do
      Burl::RecipeTimer::Launchd.new(refuses, dir, "501").install!("/x/burl-backend", {} of String => String)
    end
    File.exists?(plist).should be_false
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  # Predicted: the agent starts burl-backend through a guard that exits 0
  # when it is gone, on the 12 five-minute marks of each hour.
  it "fires on the five-minute marks through a guard" do
    plist = Burl::RecipeTimer::Launchd.plist("/Applications/burl.app/Contents/MacOS/burl-backend", {} of String => String)
    plist.should contain(%(<string>[ -x "$0" ] || exit 0; exec "$0" recipes timer run</string>))
    plist.should contain("<string>/Applications/burl.app/Contents/MacOS/burl-backend</string>")
    plist.scan(/<key>Minute<\/key>/).size.should eq(12)
    plist.should contain("<integer>55</integer>")
  end
end

describe "Burl::RecipeTimer::Notice.escape" do
  # Predicted: a quote and a backslash in a notebook name can't end the
  # AppleScript string early.
  it "escapes AppleScript's string quoting" do
    Burl::RecipeTimer::Notice.escape(%(a "b" \\c)).should eq(%(a \\"b\\" \\\\c))
  end
end

describe "Burl::RecipeTimer.program" do
  # Predicted, for each install (T3): a nix store build is named through
  # the profile, and is refused with no profile; the tarball by its
  # bin/ launcher, asked from burl-ui or burl-backend in libexec/burl;
  # burl.app by the burl-backend beside burl-ui; burl-backend itself as it
  # is; and a burl-ui with no burl-backend near it is refused.
  it "names each install's burl-backend by a path that follows upgrades" do
    home = File.tempname("home")
    Dir.mkdir_p(File.join(home, ".nix-profile", "bin"))
    File.write(File.join(home, ".nix-profile", "bin", "burl-backend"), "")
    Burl::RecipeTimer.program("/nix/store/abc-burl/bin/burl-backend", home, nil)[0].should eq(File.join(home, ".nix-profile", "bin", "burl-backend"))
    Burl::RecipeTimer.program("/opt/burl/bin/burl-backend", home, nil)[0].should eq("/opt/burl/bin/burl-backend")
    Burl::RecipeTimer.program("/nix/store/abc-burl-ui/bin/burl-ui", File.join(home, "nobody"), nil).should eq(
      {nil, "burl runs from the nix store, and no nix profile has burl-backend"})
    prefix = File.join(home, "prefix")
    Dir.mkdir_p(File.join(prefix, "bin"))
    Dir.mkdir_p(File.join(prefix, "libexec", "burl"))
    File.write(File.join(prefix, "bin", "burl-backend"), "")
    {"burl-ui", "burl-backend"}.each do |asking|
      Burl::RecipeTimer.program(File.join(prefix, "libexec", "burl", asking), home, nil)[0].should eq(File.join(prefix, "bin", "burl-backend"))
    end
    macos = File.join(home, "burl.app", "Contents", "MacOS")
    Dir.mkdir_p(macos)
    File.write(File.join(macos, "burl-backend"), "")
    Burl::RecipeTimer.program(File.join(macos, "burl-ui"), home, nil)[0].should eq(File.join(macos, "burl-backend"))
    Burl::RecipeTimer.program("/somewhere/burl-ui", home, nil)[0].should be_nil
  ensure
    FileUtils.rm_rf(home) if home
  end
end

describe "burl-backend recipes run-due on a newer notebook" do
  # Predicted: refused in one line by the stamp, nothing run or recorded,
  # the file byte-identical. Before T1 it was opened for writing, and a
  # file whose stamp moved but whose tables did not was run and recorded.
  it "refuses it without running anything" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        stamp_version(path, Burl::Migrate::CURRENT_VERSION + 1)
        before = File.read(path)
        run = timer_cli(["recipes", "run-due", path, "--now=2099-01-05T07:00"])
        run.status.should_not eq(0)
        run.stderr.lines.size.should eq(1)
        run.stderr.should contain("is a newer notebook")
        File.read(path).should eq(before)
        run_rows(path).should be_empty
      end
    end
  end
end

describe "Burl::RecipeTimer::Notice, burl-ui's footer on open (T2)" do
  # Predicted: the words drawn in REVIEW 2188's frames, one run, two, more
  # than two (with a failure counted), a reason, and the busy catch-up.
  it "says what ran while burl was closed, what couldn't, and what burl ran on opening" do
    notice = Burl::RecipeTimer::Notice
    notice.closed_runs_text([] of {String, String, Bool}).should be_nil
    notice.closed_runs_text([{"Tidy the inbox", "07:00", false}]).should eq("While burl was closed: ran Tidy the inbox at 07:00.")
    notice.closed_runs_text([{"Daily journal", "00:00", false}, {"Tidy the inbox", "07:00", false}]).should eq(
      "While burl was closed: ran Daily journal at 00:00 and Tidy the inbox at 07:00.")
    notice.closed_runs_text([{"Daily journal", "00:00", false}, {"Tidy the inbox", "07:00", true}]).should eq(
      "While burl was closed: ran Daily journal at 00:00 and Tidy the inbox failed at 07:00.")
    five = (1..5).map { |i| {"R#{i}", "07:00", i == 3} }
    notice.closed_runs_text(five).should eq("While burl was closed: ran 5 recipes, 1 failed. See each recipe's history.")
    # A group says how often, and when it last ran (note 2997).
    notice.closed_runs_text([{"Count", "10:05", false}], [14]).should eq("While burl was closed: ran Count 14 times, last at 10:05.")
    notice.closed_runs_text([{"Tidy", "00:00", false}, {"Count", "10:05", true}], [1, 3]).should eq(
      "While burl was closed: ran Tidy at 00:00 and Count failed 3 times, last at 10:05.")
    notice.opened_not_run_text("newer").should eq("Recipes didn't run while burl was closed: this notebook is a newer format. Update burl.")
    notice.busy_then_ran_text("07:00", ["Tidy the inbox"]).should eq(
      "At 07:00 this notebook was busy, so Tidy the inbox ran when you opened burl.")
    notice.busy_then_ran_text("07:00", ["A", "B"]).should eq("At 07:00 this notebook was busy, so 2 scheduled recipes ran when you opened burl.")
  end
end

private def due_done(title : String, outcome : String, reason : String? = nil, at : String = "07:00") : Burl::Recipe::Schedule::Done
  Burl::Recipe::Schedule::Done.new(title, "2026-11-26T#{at}", outcome, 0, reason)
end

describe "Burl::RecipeTimer::Notice.due_check_text, burl-ui's footer after a check" do
  # Predicted: one recipe, by how it ended. Only one that ran is said to
  # have run.
  it "says how one recipe ended" do
    notice = Burl::RecipeTimer::Notice
    notice.due_check_text([due_done("Tidy", "ran")]).should eq("Ran Tidy (07:00)")
    notice.due_check_text([due_done("Tidy", "failed", "line 3: there is no note Journal > 2026-11-26")]).should eq("Tidy failed at 07:00")
    notice.due_check_text([due_done("Tidy", "skipped", "skip if missed")]).should eq("Tidy skipped 07:00: skip if missed")
    # After a press on a todo.txt line, whose date has no time of day.
    notice.due_check_text([due_done("Tidy", "ran")], timed: false).should eq("Ran Tidy")
    notice.due_check_text([due_done("Tidy", "failed", "no")], timed: false).should eq("Tidy failed")
    notice.due_check_text([due_done("Tidy", "skipped", "skip if missed")], timed: false).should eq("Tidy skipped: skip if missed")
  end

  # Predicted: of several, each one that failed is named, first, up to two;
  # the rest are counted by how they ended.
  it "names what failed among several, and counts the rest" do
    notice = Burl::RecipeTimer::Notice
    ran = ->(n : Int32) { (1..n).map { |i| due_done("R#{i}", "ran") } }
    failed = [due_done("Tidy", "failed"), due_done("Weekly", "failed", at: "08:00"), due_done("Close", "failed"), due_done("File", "failed")]
    skipped = due_done("Late", "skipped", "skip if missed")
    notice.due_check_text(ran.call(3)).should eq("Ran 3 scheduled recipes")
    notice.due_check_text(ran.call(1) + failed.first(1)).should eq("Tidy failed at 07:00. 1 other ran")
    notice.due_check_text(ran.call(2) + failed.first(1) + [skipped]).should eq("Tidy failed at 07:00. 2 others ran, 1 was skipped")
    notice.due_check_text(failed.first(2)).should eq("Tidy failed at 07:00 and Weekly failed at 08:00")
    notice.due_check_text(failed + ran.call(1)).should eq("Tidy failed at 07:00, Weekly failed at 08:00 and 2 more failed. 1 other ran")
    notice.due_check_text(failed.first(1) + [skipped]).should eq("Tidy failed at 07:00. 1 was skipped")
    notice.due_check_text(ran.call(1) + [skipped]).should eq("Ran R1 (07:00), 1 was skipped")
    notice.due_check_text(ran.call(2) + [skipped, skipped]).should eq("Ran 2 scheduled recipes, 2 were skipped")
    notice.due_check_text([skipped, skipped]).should eq("2 scheduled recipes were skipped")
  end
end

describe "a run the timer made, in the RUN bar and the history (T2)" do
  # Predicted: the RUN bar says "while burl was closed" and the history's
  # machine column "burl closed", for this machine's run and another's;
  # a run made with burl open reads as before. The presence half and the
  # absence half are the same recipe and the same day.
  it "says burl was closed" do
    rule = BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note("Recipe: r\n  Schedule: every day at 07:00")).not_nil!
    log = Burl::Recipe::Schedule::MemoryRunLog.new
    closed = %({"written": 2, "while_closed": true})
    log.add(Burl::Recipe::Schedule::RunRecord.new("r", "2099-01-05T07:00", "me", "ran", "2099-01-05T07:00", closed))
    log.add(Burl::Recipe::Schedule::RunRecord.new("r", "2099-01-04T07:00", "a3f9ffff", "ran", "2099-01-04T07:00", closed))
    log.add(Burl::Recipe::Schedule::RunRecord.new("r", "2099-01-03T07:00", "me", "ran", "2099-01-03T07:01", %({"written": 2})))
    now = Time.utc(2099, 1, 5, 14, 32)
    Burl::Recipe::Schedule.status(rule, log, "r", "me", now).should eq("ran 07:00 while burl was closed - next Tue 07:00")
    Burl::Recipe::Schedule.history(log, "r", "me").map(&.who).should eq(
      ["this machine, burl closed", "another (a3f9), burl closed", "this machine"])
  end
end

describe Burl::RecipeTimer::StandIn do
  # Predicted: it installs and removes without touching anything, or
  # refuses with the reason it was given and stays uninstalled.
  it "installs, removes, or refuses as told" do
    takes = Burl::RecipeTimer::StandIn.new
    takes.install!("/x/burl-backend", {} of String => String)
    takes.installed?.should be_true
    takes.remove!
    takes.installed?.should be_false
    refuses = Burl::RecipeTimer::StandIn.new("this computer has no systemd user session")
    expect_raises(Burl::RecipeTimer::CannotInstall, "no systemd user session") do
      refuses.install!("/x/burl-backend", {} of String => String)
    end
    refuses.installed?.should be_false
  end
end

describe "a run claimed by another runner on this computer (backlog T1-a)" do
  # Predicted: with the occurrence already claimed (burl-ui is running it),
  # the timer's pass runs nothing and writes nothing over the claim. When
  # the claimer finishes, its row becomes the real outcome. A claim never
  # finished stays a failed run that "stopped part way". The presence half:
  # the same pass, unclaimed, runs the recipe.
  it "lets one runner in, and the other runs nothing" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
          recipe = notes.all.find { |n| n.title == "Tidy" }.not_nil!
          now = Time.utc(2099, 1, 5, 7, 0)
          ui = Burl::Recipe::Schedule::TableRunLog.new(db.db)
          ui.claim!(recipe.stable_id, "2099-01-05T07:00", Burl::DeviceId.current, "2099-01-05T07:00", acceptance.hash_of(recipe.body)).should be_true
          timer = Burl::Recipe::Schedule::TableRunLog.new(db.db, while_closed: true)
          # Both runners found it due before either claimed it: the race's
          # window. The timer reaches the occurrence second and runs nothing.
          Burl::Recipe::Schedule.run_occurrence(notes, acceptance, timer, recipe, "2099-01-05T07:00",
            "2099-01-05T07:00", Burl::DeviceId.current, false).should be_nil
          Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, timer, now).should be_empty
          rows = db.db.query_all("SELECT outcome, detail FROM recipe_runs", as: {String, String})
          rows.should eq([{"failed", Burl::Recipe::Schedule::TableRunLog::CLAIM_DETAIL}])
          Burl::Recipe::Schedule.history(ui, recipe.stable_id, Burl::DeviceId.current).map(&.note).should eq(["nothing written"])
          ui.record!(Burl::Recipe::Schedule::RunRecord.new(recipe.stable_id, "2099-01-05T07:00", Burl::DeviceId.current, "ran", "2099-01-05T07:01", %({"written": 1})), acceptance.hash_of(recipe.body)).should be_true
          db.db.query_all("SELECT outcome, ran_at, detail FROM recipe_runs", as: {String, String, String}).should eq(
            [{"ran", "2099-01-05T07:00", %({"written": 1})}])
          # Finished rows are never overwritten, by either runner.
          ui.record!(Burl::Recipe::Schedule::RunRecord.new(recipe.stable_id, "2099-01-05T07:00", Burl::DeviceId.current, "failed", "2099-01-05T07:02", %({"written": 0})), acceptance.hash_of(recipe.body)).should be_false
          # The presence half: the next day, unclaimed, the timer runs it.
          Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, timer, Time.utc(2099, 1, 6, 7, 0)).map(&.outcome).should eq(["ran"])
        ensure
          db.close
        end
      end
    end
  end
end

describe "burl-backend recipes timer remove" do
  # Predicted: an uninstall naming the burl-backend the timer runs removes
  # the timer and the list; one naming another burl-backend leaves both;
  # with nothing installed it says so and exits 0.
  it "removes the timer and its list for the install that runs it" do
    with_timer_home do |service, _|
      timer_notebook do |path|
        timer_cli(["recipes", "timer", "on", path]).status.should eq(0)
        other = timer_cli(["recipes", "timer", "remove", "--only-for=/elsewhere/bin/burl-backend"])
        {other.status, other.stdout}.should eq({0, "The recipe timer runs /opt/burl/bin/burl-backend, not /elsewhere/bin/burl-backend, so it was left as it is.\n"})
        {service.removes, File.exists?(Burl::RecipeTimer::List.path)}.should eq({0, true})
        mine = timer_cli(["recipes", "timer", "remove", "--only-for=/opt/burl/bin/burl-backend"])
        {mine.status, mine.stdout}.should eq({0, "Removed the recipe timer and its list of notebooks.\n"})
        {service.removes, File.exists?(Burl::RecipeTimer::List.path)}.should eq({1, false})
        timer_cli(["recipes", "timer", "remove"]).stdout.should eq("No recipe timer on this computer, so nothing was removed.\n")
      end
    end
  end

  # Predicted: each service reads back the program its unit runs, which
  # is what `--only-for` is compared with.
  it "reads back the program an installed unit runs" do
    dir = File.tempname("units")
    ok = Burl::RecipeTimer::Runner.new { |_, _| {0, ""} }
    systemd = Burl::RecipeTimer::Systemd.new(ok, dir)
    systemd.program.should be_nil
    systemd.install!("/home/me/.nix-profile/bin/burl-backend", {} of String => String)
    systemd.program.should eq("/home/me/.nix-profile/bin/burl-backend")
    launchd = Burl::RecipeTimer::Launchd.new(ok, dir, "501")
    launchd.install!("/Applications/A & B/burl.app/Contents/MacOS/burl-backend", {} of String => String)
    launchd.program.should eq("/Applications/A & B/burl.app/Contents/MacOS/burl-backend")
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

describe "Burl::RecipeTimer.repoint" do
  # Predicted: a timer whose burl-backend is gone is pointed at this
  # burl's; one whose burl-backend is still there, or no timer at all, is
  # left alone. The presence half and the absence half differ only in
  # whether the old program exists.
  it "re-points a timer whose burl moved, and nothing else" do
    dir = File.tempname("moved")
    Dir.mkdir_p(dir)
    still = File.join(dir, "burl-backend")
    File.write(still, "")
    service = FakeService.new
    Burl::RecipeTimer.repoint(service, "/new/burl.app/Contents/MacOS/burl-backend").should be_nil
    service.install!(still, {} of String => String)
    Burl::RecipeTimer.repoint(service, "/new/burl.app/Contents/MacOS/burl-backend").should be_nil
    service.install!("/old/burl.app/Contents/MacOS/burl-backend", {} of String => String)
    Burl::RecipeTimer.repoint(service, "/new/burl.app/Contents/MacOS/burl-backend").should eq("/new/burl.app/Contents/MacOS/burl-backend")
    service.program.should eq("/new/burl.app/Contents/MacOS/burl-backend")
    Burl::RecipeTimer.place("/Applications/Tools/burl.app/Contents/MacOS/burl-backend").should eq("/Applications/Tools/burl.app")
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

# The list as home-manager's services.burl-recipes writes it (plan 430
# RECIPE-TIMERS T4, nix/recipes-unit/home-module.nix).
private def declare_timer(notebooks : Array(String)) : Nil
  path = Burl::RecipeTimer::List.path
  Dir.mkdir_p(File.dirname(path))
  File.write(path, {notebooks: notebooks, set_by: "home-manager"}.to_json)
end

describe "a recipe timer set in home-manager" do
  # Predicted: with the list declared, on, off and remove change neither
  # the list nor the units and say where the timer is set; status says so;
  # the timer still runs the declared notebooks. The control half, the
  # same list without set_by, is turned off as usual.
  it "is left to home-manager by on, off, remove and re-point" do
    with_timer_home do |service, _|
      timer_notebook do |path|
        declare_timer([path])
        before = File.read(Burl::RecipeTimer::List.path)
        Burl::RecipeTimer::List.declared?.should be_true
        Burl::RecipeTimer::List.read.should eq([path])

        on = timer_cli(["recipes", "timer", "on", path])
        {on.status, on.stderr}.should eq({1, "burl-backend: The recipe timer is set outside burl (services.burl-recipes). Change it there\n"})
        off = timer_cli(["recipes", "timer", "off", path])
        {off.status, off.stderr}.should eq({1, "burl-backend: The recipe timer is set outside burl (services.burl-recipes). Change it there\n"})
        removed = timer_cli(["recipes", "timer", "remove", "--only-for=/opt/burl/bin/burl-backend"])
        {removed.status, removed.stdout}.should eq({0, "The recipe timer is set outside burl, so it was left as it is.\n"})
        Burl::RecipeTimer.repoint(service, "/new/bin/burl-backend").should be_nil
        {service.installs.size, service.removes}.should eq({0, 0})
        File.read(Burl::RecipeTimer::List.path).should eq(before)
        timer_cli(["recipes", "timer", "status"]).stdout.lines.last.should eq(
          "timer: set outside burl, fake timer")

        File.write(Burl::RecipeTimer::List.path, {notebooks: [path]}.to_json)
        Burl::RecipeTimer::List.declared?.should be_false
        timer_cli(["recipes", "timer", "off", path]).status.should eq(0)
        File.exists?(Burl::RecipeTimer::List.path).should be_false
      end
    end
  end

  # Predicted: the declared list is the one `timer run` checks; the
  # recipe due at 07:00 runs.
  it "runs the notebooks home-manager lists" do
    with_timer_home do |_, _|
      timer_notebook do |path|
        declare_timer([path])
        run = timer_cli(["recipes", "timer", "run", "--now=2099-01-05T07:00"])
        run.status.should eq(0)
        Burl::RecipeTimer::Checks.read[path].outcome.should eq("ran")
      end
    end
  end
end
