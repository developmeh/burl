require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# The Serve panel's list of burls on this network (plan 411, D1-2), on a
# real `App` with no window, driven by the script verbs a person's keys
# reach. The listing is the fake a golden draws, which records `#close`.
class Burl::UI::App
  def spec_disc_fake : Burl::Discovery::FakeListing?
    disc_source.as?(Burl::Discovery::FakeListing)
  end

  # Where a frame drew each row, as `#draw_disc_section` records it, with
  # no window to draw one.
  def spec_disc_rows_drawn(urls : Array(String)) : Nil
    @disc_row_rects = urls.map_with_index { |u, i| {10, 100 + 45 * i, 400, 44, u} }
  end

  def spec_freeze_serve : Nil
    freeze_decorate_panel!("panel.serve")
  end

  def spec_own_fingerprint : String?
    own_host_fingerprint
  end

  def spec_address : String
    @pull_url_field.text
  end
end

# A fresh database and a throwaway settings file, as every App spec here
# builds its own (`clean_leave_spec.cr`).
private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the Serve panel's listing" do
  # A LAN row leaves when the panel closes, and the listing's sockets go
  # with it (frame 06; ADR-0034 §6, nothing listens once the panel is
  # shut). The frame's check runs first thing every frame, so calling it
  # here is the frame after the panel left.
  it "is closed on the first frame after the panel leaves" do
    with_app do |db, notes|
      app = Burl::UI::App.new(notes, db)
      app.spec_step("serve,disc:lan")
      fake = app.spec_disc_fake.not_nil!
      app.spec_step("escape")
      app.close_discovery_if_shut!
      fake.closed?.should be_true
      app.disc_source.should be_nil
    end
  end

  # The absence control for the example above: the same frame check with
  # the panel still up leaves the listing open, so `closed?` can be false.
  it "stays open while the panel is up" do
    with_app do |db, notes|
      app = Burl::UI::App.new(notes, db)
      app.spec_step("serve,disc:lan")
      fake = app.spec_disc_fake.not_nil!
      app.close_discovery_if_shut!
      fake.closed?.should be_false
      app.disc_source.should be(fake)
    end
  end

  it "asks the listing to look again only when no look is running" do
    with_app do |db, notes|
      app = Burl::UI::App.new(notes, db)
      app.spec_step("serve,disc:lan,disc-look-again")
      app.spec_disc_fake.not_nil!.looks.should eq(1)
      app.spec_step("disc:reasking,disc-look-again")
      app.spec_disc_fake.not_nil!.looks.should eq(0)
    end
  end

  # A goodbye between the draw and the release removes a row, and every
  # row after it moves up one index. The click fills the host that was
  # drawn under the pointer: the second row, 192.168.1.40, not the third
  # row's host, which is now second.
  it "fills the address of the row drawn under the click, after a row leaves" do
    with_app do |db, notes|
      app = Burl::UI::App.new(notes, db)
      app.spec_step("serve,disc:lan")
      drawn = Burl::UI::DiscFixtures::AB12
      app.spec_disc_rows_drawn([Burl::UI::DiscFixtures::MAC, drawn, Burl::UI::DiscFixtures::C7E0].map(&.base_url))
      after_goodbye = Burl::Discovery::Listing::Snapshot.new(Burl::Discovery::Listing::State::Listed,
        [Burl::UI::DiscFixtures::MAC, Burl::UI::DiscFixtures::C7E0], taken_at: Burl::UI::DiscFixtures::AT)
      app.use_discovery_source!(Burl::Discovery::FakeListing.new(after_goodbye))
      app.disc_click_at?(20, 100 + 45 + 10).should be_true
      app.spec_address.should eq(drawn.base_url)
    end
  end

  # Decorate draws the frozen panel as the opened panel draws (plan 186
  # 9b, F-b), so it needs the list's first look, kept from frame to frame
  # while the freeze lasts.
  it "gives Decorate's frozen panel the first look, and keeps it while frozen" do
    with_app do |db, notes|
      app = Burl::UI::App.new(notes, db)
      app.spec_step("decorate")
      app.spec_freeze_serve
      app.decorate_frozen.should eq("panel.serve")
      app.close_discovery_if_shut!
      app.disc_source.should_not be_nil
      fake = app.spec_disc_fake.not_nil!
      fake.snapshot.state.looking?.should be_true
      fake.closed?.should be_false
      app.spec_step("escape")
      app.close_discovery_if_shut!
      fake.closed?.should be_true
      app.disc_source.should be_nil
    end
  end
end

describe "the Serve panel's own fingerprint" do
  # Every burl window on a machine serves under the one host key, so the
  # list hides this machine's server by that key even in a window that
  # is not serving. Read, never minted.
  it "is the machine's host key, read whether or not this window serves" do
    previous = ENV["XDG_CONFIG_HOME"]?
    with_test_dir do |config|
      ENV["XDG_CONFIG_HOME"] = config
      begin
        with_app do |db, notes|
          app = Burl::UI::App.new(notes, db)
          app.spec_own_fingerprint.should be_nil
          File.exists?(Burl::Serve::HostKey.path).should be_false
          key = Burl::Serve::HostKey.load
          app.spec_own_fingerprint.should eq(key.fingerprint)
        end
      ensure
        previous ? (ENV["XDG_CONFIG_HOME"] = previous) : ENV.delete("XDG_CONFIG_HOME")
      end
    end
  end
end

# UDP 5353 sockets this process holds: the entries of `/proc/net/udp` on
# port 14E9 (5353 in hex) whose inode is one of this process's open
# descriptors. `/proc/net/udp` lists the whole network namespace, so the
# inode match is what keeps another process's 5353 (Avahi, a neighbour's
# test) out of the count.
private def own_5353_sockets : Int32
  inodes = File.read_lines("/proc/net/udp").compact_map do |line|
    fields = line.split
    fields[9]? if fields[1]?.try(&.ends_with?(":14E9"))
  end
  Dir.children("/proc/self/fd").count do |fd|
    target = File.readlink("/proc/self/fd/#{fd}") rescue nil
    target && inodes.any? { |inode| target == "socket:[#{inode}]" }
  end
end

private def eventually(seconds : Float64, &)
  deadline = Time.instant + seconds.seconds
  until yield
    return false if Time.instant > deadline
    sleep 20.milliseconds
  end
  true
end

# Whether this process can do what the browser's `#open` does: bind 5353
# and join the mDNS group. The nix build sandbox has no multicast route,
# so the join fails there and the browser holds nothing; a probe for its
# socket would then be measuring the sandbox.
private def can_join_mdns? : Bool
  socket = UDPSocket.new(Socket::Family::INET)
  socket.reuse_address = true
  socket.reuse_port = true
  socket.bind("0.0.0.0", 5353)
  socket.join_group(Socket::IPAddress.new("224.0.0.251", 5353))
  true
rescue Socket::Error
  false
ensure
  socket.try(&.close)
end

describe "the Serve panel's live listing" do
  # ADR-0034 §6 holds while the panel is shut: the browser's socket on
  # 5353 exists only between opening the panel and the first frame after
  # it leaves. Both halves are measured on this process's own descriptors,
  # so the absence after Escape is an absence of a socket that was there.
  it "holds UDP 5353 while the panel is open, and not after it leaves" do
    # Pending, counted and named, where the browser could not bind either:
    # in the nix sandbox. There the pair is measured by the real-display
    # pass on a host with a route (plan 411, D1-2).
    pending!("no multicast route here, so the browser cannot hold 5353") unless can_join_mdns?
    previous = ENV["XDG_CONFIG_HOME"]?
    with_test_dir do |config|
      # An empty config directory, so no recent host is probed.
      ENV["XDG_CONFIG_HOME"] = config
      begin
        with_app do |db, notes|
          app = Burl::UI::App.new(notes, db)
          app.discovery_live = true
          own_5353_sockets.should eq(0)
          app.spec_step("serve")
          eventually(5.0) { own_5353_sockets == 1 }.should be_true
          app.spec_step("escape")
          app.close_discovery_if_shut!
          # `Lister#close` returns at once and the socket goes off the
          # frame's thread, so the release is waited for, within a bound.
          eventually(2.0) { own_5353_sockets == 0 }.should be_true
        end
      ensure
        previous ? (ENV["XDG_CONFIG_HOME"] = previous) : ENV.delete("XDG_CONFIG_HOME")
      end
    end
  end
end

describe "Burl::UI::App.disc_ago" do
  now = Time.utc(2026, 10, 16, 14, 32, 0)

  it "says seconds, minutes, hours and days at each unit's edge" do
    {
      {59.seconds, "59 s ago"},
      {60.seconds, "1 min ago"},
      {59.minutes + 59.seconds, "59 min ago"},
      {1.hour, "1 h ago"},
      {23.hours + 59.minutes, "23 h ago"},
      {1.day, "1 day ago"},
      {6.days + 23.hours, "6 days ago"},
    }.each do |span, want|
      Burl::UI::App.disc_ago(now - span, now).should eq(want)
    end
  end

  # Frame 05 writes "9 Oct" for a name a week old.
  it "says the date once it is a week old" do
    Burl::UI::App.disc_ago(now - 7.days, now).should eq("9 Oct")
  end

  # Recent hosts store UTC. A pull at 21:00 on 9 Oct in New York is
  # 01:00 on 10 Oct in UTC, and the person pulled on the 9th.
  it "says the date on this machine's clock" do
    new_york = Time::Location.fixed(-4 * 3600)
    at = Time.utc(2026, 10, 10, 1, 0, 0)
    Burl::UI::App.disc_ago(at, at + 8.days, new_york).should eq("9 Oct")
  end

  it "says the year when it is not this year" do
    Burl::UI::App.disc_ago(now - 400.days, now, Time::Location::UTC).should eq("11 Sep 2025")
  end

  # A clock that has gone backwards reads as just now, not as negative.
  it "never says a negative age" do
    Burl::UI::App.disc_ago(now + 5.seconds, now).should eq("0 s ago")
  end
end

# A config directory of its own, so this machine's real host key is never
# read or minted.
private def with_config_home(&)
  previous = ENV["XDG_CONFIG_HOME"]?
  with_test_dir do |config|
    ENV["XDG_CONFIG_HOME"] = config
    begin
      yield
    ensure
      previous ? (ENV["XDG_CONFIG_HOME"] = previous) : ENV.delete("XDG_CONFIG_HOME")
    end
  end
end

# A live panel whose listings are fakes, each recorded with the
# fingerprint it was built to hide. Nothing binds 5353.
private def recording_listings(app : Burl::UI::App) : Array(Tuple(String?, Burl::Discovery::FakeListing))
  built = [] of Tuple(String?, Burl::Discovery::FakeListing)
  app.discovery_live = true
  app.disc_live_listing = ->(own : String?) do
    fake = Burl::Discovery::FakeListing.new(
      Burl::Discovery::Listing::Snapshot.new(
        Burl::Discovery::Listing::State::Looking, look_progress: 0.0, taken_at: Time.utc))
    built << {own, fake}
    fake.as(Burl::Discovery::Listing::Source)
  end
  built
end

# BUG DISCLOOSE, item 2. The list hides this machine's own server by its
# host key. A machine that has never served has no key, and the key can
# be minted by another process while the panel is open.
describe "the Serve panel's live listing and this machine's host key" do
  it "hides this machine's server when `burl-backend serve` mints the key while the panel is open" do
    with_config_home do
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        built.map(&.[0]).should eq([nil] of String?)

        # A frame with still no key keeps the listing and its look.
        app.tend_discovery!
        built.size.should eq(1)

        # What `burl-backend serve` does first (`cli.cr`'s serve verb).
        minted = Burl::Serve::HostKey.load.fingerprint
        app.tend_discovery!
        built.map(&.[0]).should eq([nil, minted])
        built[0][1].closed?.should be_true
        app.disc_source.should be(built[1][1])

        # Once the listing knows the key, a frame keeps it.
        app.tend_discovery!
        built.size.should eq(2)
      end
    end
  end

  # The absence control: a key there before the panel opened is hidden
  # from the first listing, and no frame rebuilds it.
  it "builds one listing when the key was there before the panel opened" do
    with_config_home do
      minted = Burl::Serve::HostKey.load.fingerprint
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        app.tend_discovery!
        built.map(&.[0]).should eq([minted])
      end
    end
  end

  # BUG DISCKEY, item 1. A key replaced while the panel is open: the
  # listing built to hide the old one is rebuilt to hide the new one.
  it "hides the new key when this machine's key is replaced while the panel is open" do
    with_config_home do
      old = Burl::Serve::HostKey.load.fingerprint
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        app.tend_discovery!
        built.map(&.[0]).should eq([old])

        File.delete(Burl::Serve::HostKey.path)
        replaced = Burl::Serve::HostKey.load.fingerprint
        replaced.should_not eq(old)
        app.tend_discovery!
        built.map(&.[0]).should eq([old, replaced])
        built[0][1].closed?.should be_true
        app.disc_source.should be(built[1][1])

        app.tend_discovery!
        built.size.should eq(2)
      end
    end
  end

  # The control for the cheap check: a key file rewritten with the same
  # key (a new inode, so it is re-read) keeps the listing, and so does a
  # key file deleted while a server may still hold the key in memory.
  it "keeps the listing when the key file changes but the key does not" do
    with_config_home do
      key = Burl::Serve::HostKey.load
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        app.tend_discovery!

        path = Burl::Serve::HostKey.path
        File.delete(path)
        File.write(path, key.hex + "\n")
        app.tend_discovery!
        built.size.should eq(1)

        File.delete(path)
        app.tend_discovery!
        built.size.should eq(1)
        app.disc_source.should be(built[0][1])
      end
    end
  end

  # What makes the check cheap: a frame reads the key only when the
  # file's inode or mtime moved. A new key written into the same inode
  # with its mtime put back is not read; touching the mtime reads it.
  it "reads the key only when the key file's inode or mtime moves" do
    with_config_home do
      old = Burl::Serve::HostKey.load.fingerprint
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        app.tend_discovery!

        path = Burl::Serve::HostKey.path
        mtime = File.info(path).modification_time
        other = Burl::Serve::HostKey.generate
        File.open(path, "r+") { |file| file.truncate(0); file.puts(other.hex) }
        File.utime(mtime, mtime, path)
        app.tend_discovery!
        built.map(&.[0]).should eq([old])

        File.touch(path, mtime + 1.second)
        app.tend_discovery!
        built.map(&.[0]).should eq([old, other.fingerprint])
      end
    end
  end

  # `HostKey.load` writes a key into an empty key file in place: it
  # truncates, then writes. A frame between the two sees an empty file,
  # and the write that follows usually lands in the same mtime tick, on
  # the same inode. The size moves, so the key is still read.
  it "reads a key that fills an empty key file within one mtime tick" do
    with_config_home do
      old = Burl::Serve::HostKey.load.fingerprint
      with_app do |db, notes|
        app = Burl::UI::App.new(notes, db)
        built = recording_listings(app)
        app.spec_step("serve")
        app.tend_discovery!

        path = Burl::Serve::HostKey.path
        File.open(path, "r+", &.truncate(0))
        tick = File.info(path).modification_time
        app.tend_discovery!
        built.map(&.[0]).should eq([old])

        other = Burl::Serve::HostKey.generate
        File.open(path, "r+", &.puts(other.hex))
        File.utime(tick, tick, path)
        app.tend_discovery!
        built.map(&.[0]).should eq([old, other.fingerprint])
      end
    end
  end
end

# The header counts down to the listing's next look instead of up from
# the last one. The look repeats `Listing::REASK` after the last one
# ended, so the seconds left are that interval less the time since.
describe "Burl::UI::App.disc_next_look" do
  now = Time.utc(2026, 11, 16, 14, 32, 0)

  it "counts the re-ask interval down from the end of the last look" do
    {0, 3, 14, 15}.each do |since|
      Burl::UI::App.disc_next_look(now - since.seconds, now).should eq(Burl::Discovery::Listing::REASK.total_seconds.to_i - since)
    end
  end

  it "reaches 0 when the look is due and stays there, never negative" do
    Burl::UI::App.disc_next_look(now - 15.seconds, now).should eq(0)
    Burl::UI::App.disc_next_look(now - 40.seconds, now).should eq(0)
  end

  # A fraction of a second left is still a second: the count must not
  # claim 0 until the look is actually due.
  it "rounds up, so it never shows 0 before the look is due" do
    Burl::UI::App.disc_next_look(now - 14.5.seconds, now).should eq(1)
  end

  # Absence control for the "never negative" example: a clock that went
  # backwards reads as a full interval left, not more than one.
  it "never claims more than one interval" do
    Burl::UI::App.disc_next_look(now + 5.seconds, now).should eq(15)
  end
end
