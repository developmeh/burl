require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`, which is a
# property the first describe block below asserts rather than assumes.
require "../src/burl/instance"

# Each example gets its own cache dir, because the socket lives in
# `Database.lock_dir` and that reads `XDG_CACHE_HOME`. Without it
# they would share a directory with each other and with whatever burl
# the person running the suite has open — which is #416's hazard used as
# a test isolation seam rather than met as a bug.
private SHORT_BASES = ["/tmp", "/var/tmp", Dir.tempdir]

# The shortest writable base this machine offers, because an `AF_UNIX`
# path is capped at 107 bytes **for the whole path** and the socket sits
# under `XDG_CACHE_HOME`.
#
# **This is not tidiness, it is the difference between testing the
# feature and testing the guard.** This repo's own `TMPDIR` under a
# nix-shell is **143 bytes before anything is appended**, so a cache dir
# from `File.tempname` cannot host a socket at all here and every
# example would exercise the too-long path instead — passing, while
# proving nothing about delivery. The `nix` sandbox's `/build` is short
# and would have hidden that completely: **green there, green here, and
# a different code path in each.**
private def short_cache_base : String
  SHORT_BASES.each do |base|
    return base if Dir.exists?(base) && File::Info.writable?(base) &&
                   base.bytesize <= 20
  end
  # Loud rather than skipped. An environment that cannot host the test
  # should say so, not report a pass.
  raise "no writable base under 20 bytes for a unix socket " \
        "(tried #{SHORT_BASES.join(", ")}); this environment cannot host these examples"
end

private def with_isolated_cache(&)
  cache = File.join(short_cache_base, "bi#{Random::Secure.hex(6)}")
  Dir.mkdir_p(cache)
  previous = ENV["XDG_CACHE_HOME"]?
  ENV["XDG_CACHE_HOME"] = cache
  begin
    yield
  ensure
    previous ? (ENV["XDG_CACHE_HOME"] = previous) : ENV.delete("XDG_CACHE_HOME")
    FileUtils.rm_rf(cache)
  end
end

# A real `.burl` at a scratch path, since the socket key is the file's
# device and inode and there is nothing to key on until the file exists.
private def with_instance_db(&)
  with_isolated_cache do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      yield path
    end
  end
end

private def listening(path : String, vet : Proc(String, Bool)? = nil, &)
  listener = Burl::Instance.listen(path, vet)
  listener.should_not be_nil
  listener = listener.not_nil!
  begin
    yield listener
  ensure
    listener.close
  end
end

# A socket in the lock directory that accepts and never answers: a burl
# that is alive and too busy to reply. Connections are held open, not
# closed, so the sender sees silence rather than a hang-up.
private def silent_socket(&)
  path = File.join(Burl::Database.lock_dir, "#{"e" * 32}.sock")
  Dir.mkdir_p(File.dirname(path))
  server = UNIXServer.new(path)
  held = [] of UNIXSocket
  spawn do
    while socket = server.accept?
      held << socket
    end
  rescue IO::Error
  end
  begin
    yield path
  ensure
    held.each { |s| s.close rescue nil }
    server.close rescue nil
    File.delete(path) rescue nil
  end
end

# #520's delivery seam: reaching the burl that already holds a `.burl`.
#
# **These run with no display and no window**, which is the whole reason
# the transport lives in `backend/`. `app_burl_links.cr` argues the same
# split one layer up for the address grammar. A seam whose only test is a
# desktop pass is a seam that gets tested once.
# Frames of the window, for up to three seconds, until `handoff` has a socket.
private def follow_until_bound(handoff : Burl::Instance::Handoff, path : String) : Nil
  deadline = Time.instant + 3.seconds
  until handoff.identity || Time.instant > deadline
    handoff.follow(path)
    sleep 20.milliseconds
  end
end

describe Burl::Instance do
  describe "a handoff is the UI's, and that is a property of the requires" do
    # `discovery_spec.cr`'s shape, one subsystem over and for its reason:
    # **this is the only thing in `src/burl/` that pulls in `socket`.**
    # A `require` added to either of these files would put Crystal's
    # socket machinery into a binary that performs no handoff -- and
    # `burl-mcp` is exactly that binary, with every spec here still
    # green.
    #
    # `ui.cr` carries its own `require "burl-backend/burl/instance"`, the
    # way `app_serve.cr` carries `serve`'s: beside the file that uses it
    # rather than hoisted into a base graph everything inherits.
    {"burl.cr", "mcp.cr"}.each do |file|
      it "is not required from src/#{file}" do
        source = File.read(File.join(__DIR__, "..", "src", file))
        source.should_not match(/require ".*instance/)
      end
    end
  end

  describe ".socket_path_for" do
    # The directory is shared with the save lock, so two burls with
    # different `XDG_CACHE_HOME` miss each other's socket and lock alike
    # (#416). Both are keyed on device and inode, so one notebook's
    # socket and lock share a stem and differ in the suffix.
    it "sits in the save lock's directory, under the lock's stem" do
      with_instance_db do |path|
        lock = Burl::Database.lock_path_for(path)
        socket = Burl::Instance.socket_path_for(path)

        File.dirname(socket).should eq(File.dirname(lock))
        File.basename(socket, ".sock").should eq(File.basename(lock, ".lock"))
        socket.should end_with(".sock")
      end
    end

    # A hard link has a realpath of its own, so a socket keyed on
    # spelling gave a launch through one no socket to find, and it started
    # a second burl on the open notebook (plan 285 backlog). The copy is
    # the control: the same bytes in a different file must not match, or
    # the key is the content and not the file.
    it "gives a hard link the same socket and identity, and a copy its own" do
      with_instance_db do |path|
        link = File.tempname("burl-spec-instance-hardlink", ".burl")
        copy = File.tempname("burl-spec-instance-copy", ".burl")
        File.link(path, link)
        File.copy(path, copy)
        begin
          File.realpath(link).should_not eq(File.realpath(path))
          Burl::Instance.socket_path_for(link).should eq(Burl::Instance.socket_path_for(path))
          Burl::Instance.identity(link).should eq(Burl::Instance.identity(path))

          Burl::Instance.socket_path_for(copy).should_not eq(Burl::Instance.socket_path_for(path))
          Burl::Instance.identity(copy).should_not eq(Burl::Instance.identity(path))
        ensure
          File.delete(link) rescue nil
          File.delete(copy) rescue nil
        end
      end
    end

    it "raises File::Error for a path with nothing at it" do
      with_scratch_path do |path|
        expect_raises(File::Error) { Burl::Instance.identity(path) }
      end
    end

    # **Two spellings of one file must be one socket AND one identity.**
    # The socket is a hash of the identity, so the socket half follows.
    # The identity half once failed: the first version of this sent `File.expand_path` in the message and compared against
    # `File.expand_path` at the far end, so a `.burl` reached through a
    # symlink matched the socket, arrived, and was **silently
    # discarded** -- a handoff that appears to do nothing, with no error
    # on either side.
    #
    # Asserted over one real symlink rather than by reading the two
    # functions and agreeing they look alike.
    it "gives a symlinked path the same socket and the same identity" do
      with_instance_db do |path|
        link = File.tempname("burl-spec-instance-link", ".burl")
        File.symlink(path, link)
        begin
          Burl::Instance.socket_path_for(link).should eq(Burl::Instance.socket_path_for(path))
          Burl::Instance.identity(link).should eq(Burl::Instance.identity(path))

          # ## The controls, and they are assertions rather than a fact
          # ## somebody checked in a shell once
          #
          # The first draft justified this example by my having run
          # `readlink -f /tmp` **on the development host** — which is a
          # different population from the one the gate runs in.
          # `nix flake check` builds with `TMPDIR=/build`, a different
          # filesystem nobody has looked at. A justification that lives
          # outside the thing it justifies cannot travel with it.
          #
          # Two spellings, genuinely different, or everything above is
          # one string compared with itself:
          link.should_not eq(path)
          # And `identity` actually **resolved** rather than handing back
          # what it was given. This is the sharper of the two: a
          # `realpath` that became a no-op would still satisfy the line
          # above and would fail here — and it is true whether or not the
          # tmpdir is itself symlinked, so it needs no fact about the
          # host to mean something.
          Burl::Instance.identity(link).should_not eq(link)
        ensure
          File.delete(link) rescue nil
        end
      end
    end

    it "gives two databases two sockets" do
      with_instance_db do |a|
        with_scratch_path do |b|
          Burl::Database.create(b).close
          Burl::Instance.socket_path_for(a).should_not eq(Burl::Instance.socket_path_for(b))
        end
      end
    end
  end

  describe ".deliver" do
    # The case a cold start takes on every ordinary launch. A false here
    # means "carry on starting", and a raise would be a link reporting an
    # error when the honest answer is "open it yourself".
    it "is false when nothing is listening, and does not raise" do
      with_instance_db do |path|
        Burl::Instance.deliver(path, "open #{path}").should be_false
      end
    end

    it "reaches a listener and comes back true" do
      with_instance_db do |path|
        listening(path) do |listener|
          Burl::Instance.deliver(path, "open #{path}").should be_true
          # The ack is emitted after queueing, so a true here means the
          # request is *held*, not merely received.
          listener.take.should eq(["open #{path}"])
        end
      end
    end

    # A sender holding a symlink reaches the instance holding the real
    # file, and the line it queues survives the round trip unmangled.
    #
    # **What this does NOT reach, stated because the name would
    # otherwise imply it:** the receiver's own `wanted == held`
    # comparison lives in `ui.cr`'s frame loop and **no backend spec can
    # execute it**. This proves the two ends compute the same spelling
    # and that the transport preserves it; that `ui.cr` then compares
    # against `identity(its own path)` rather than against
    # `expand_path` is a fact about a file this suite does not load.
    #
    # It is also mildly circular by construction — the message is built
    # with `identity(link)` and compared against `identity(path)`, which
    # is the assertion two examples up, wrapped in a delivery. The part
    # that is new is the round trip.
    #
    # The comparison itself is demonstrated on the real display or not
    # at all.
    it "delivers through a symlink, and the line survives the round trip" do
      with_instance_db do |path|
        link = File.tempname("burl-spec-instance-deliver-link", ".burl")
        File.symlink(path, link)
        begin
          listening(path) do |listener|
            Burl::Instance.deliver(link, "open #{Burl::Instance.identity(link)}").should be_true
            # What `ui.cr` compares against is `identity(its own path)`.
            listener.take.should eq(["open #{Burl::Instance.identity(path)}"])
          end
        ensure
          File.delete(link) rescue nil
        end
      end
    end

    # The second launch through a hard link (plan 285 backlog): the
    # sender reaches the listener holding the other name, and the line it
    # queues is the one `ui.cr` compares with `identity(its own path)`.
    it "delivers through a hard link to the listener holding the other name" do
      with_instance_db do |path|
        link = File.tempname("burl-spec-instance-deliver-hardlink", ".burl")
        File.link(path, link)
        begin
          listening(path) do |listener|
            Burl::Instance.deliver(link, "open #{Burl::Instance.identity(link)}").should be_true
            listener.take.should eq(["open #{Burl::Instance.identity(path)}"])
          end
        ensure
          File.delete(link) rescue nil
        end
      end
    end

    it "refuses a request carrying a newline rather than truncating it" do
      with_instance_db do |path|
        # A newline is the terminator, so half a path would be delivered
        # and the wrong file opened. Loud beats short.
        expect_raises(Burl::Instance::Error, /newline/) do
          Burl::Instance.deliver(path, "open /tmp/a\nopen /tmp/b")
        end
      end
    end

    # **The debris case, and it is why nothing reads the directory to
    # decide whether burl is running.** A socket file outlives the
    # process that bound it; its presence proves nothing.
    #
    # `.deliver` reports it and **does not clear it**: a failed connect
    # and the delete that would follow are two moments, and another burl
    # can bind in between. `.listen` is the one caller that clears
    # debris, because it is the only one that needs the path and holds
    # the outcome either way.
    it "reports a socket nobody is listening on as nobody home, and leaves it alone" do
      with_instance_db do |path|
        socket = Burl::Instance.socket_path_for(path)
        # Exactly what a kill -9 leaves: the file, with nothing behind it.
        Dir.mkdir_p(File.dirname(socket))
        File.write(socket, "")

        Burl::Instance.deliver(path, "open #{path}").should be_false
        File.exists?(socket).should be_true
      end
    end
  end

  # **The defect this found, pinned so it cannot come back.** An
  # `AF_UNIX` path is capped at 107 bytes for the whole path, and the
  # socket lives under a user-controlled `XDG_CACHE_HOME`. Before the
  # guard, a long one raised `ArgumentError` out of `UNIXServer.new`,
  # through `listen`, out of `ui.cr` — **burl would not open at all**,
  # because of a feature the person never asked for.
  describe "a path too long for a unix socket" do
    it "degrades to the behaviour before this file existed, rather than raising" do
      # Deep enough to cross 107 by construction, and asserted rather
      # than assumed so the example cannot quietly stop testing the
      # thing it is named for.
      deep = File.join(short_cache_base, "b#{Random::Secure.hex(4)}", "x" * 60, "y" * 60)
      Dir.mkdir_p(deep)
      previous = ENV["XDG_CACHE_HOME"]?
      ENV["XDG_CACHE_HOME"] = deep
      begin
        with_scratch_path do |path|
          Burl::Database.create(path).close
          Burl::Instance.socket_path_for(path).bytesize.should be > Burl::Instance::SOCKET_PATH_MAX
          Burl::Instance.addressable?(path).should be_false

          # All three degrade, and none of them raises. `listen`
          # answering nil is the one that mattered: it is what `ui.cr`
          # calls unconditionally at startup.
          Burl::Instance.listen(path).should be_nil
          Burl::Instance.deliver(path, "open #{path}").should be_false
          Burl::Instance.holder?(path).should be_false
        end
      ensure
        previous ? (ENV["XDG_CACHE_HOME"] = previous) : ENV.delete("XDG_CACHE_HOME")
        FileUtils.rm_rf(deep)
      end
    end

    # The control for the example above: the ordinary cache dir these
    # specs use is **under** the limit, so "degrades" above is a
    # statement about long paths rather than about every path. Without
    # this, a `socket_path_for` that always returned something too long
    # would satisfy the whole describe block.
    it "is addressable at an ordinary cache path, so the guard is about length" do
      with_instance_db do |path|
        Burl::Instance.socket_path_for(path).bytesize.should be <= Burl::Instance::SOCKET_PATH_MAX
        Burl::Instance.addressable?(path).should be_true
      end
    end
  end

  # #520 S2: an import link names no file, so it goes to the most
  # recently opened running burl -- Paul's fork A, a deliberate guess.
  describe ".deliver_to_most_recent" do
    it "reaches the newest listener, and only it" do
      with_instance_db do |older|
        with_scratch_path do |newer|
          Burl::Database.create(newer).close
          listening(older) do |old_listener|
            listening(newer) do |new_listener|
              File.touch(Burl::Instance.socket_path_for(older), Time.utc - 1.minute)
              File.touch(Burl::Instance.socket_path_for(newer), Time.utc)
              Burl::Instance.deliver_to_most_recent("import burl://import/h:1/t").should be_true
              new_listener.take.should eq(["import burl://import/h:1/t"])
              old_listener.take.should be_empty

              # And the order is the mtime's, not creation's: swap them.
              File.touch(Burl::Instance.socket_path_for(older), Time.utc + 1.minute)
              Burl::Instance.deliver_to_most_recent("again").should be_true
              old_listener.take.should eq(["again"])
              new_listener.take.should be_empty
            end
          end
        end
      end
    end

    # A socket file outlives a crashed burl. The newest being debris must
    # not swallow the link: the connect fails and the next is tried.
    it "skips a stale newest socket and reaches the next one down" do
      with_instance_db do |path|
        listening(path) do |listener|
          File.touch(Burl::Instance.socket_path_for(path), Time.utc - 1.minute)
          debris = File.join(Burl::Database.lock_dir, "#{"f" * 32}.sock")
          File.write(debris, "")
          File.touch(debris, Time.utc)
          Burl::Instance.deliver_to_most_recent("import x").should be_true
          listener.take.should eq(["import x"])
        end
      end
    end

    it "is false when no burl is running, and does not raise" do
      with_isolated_cache do
        Burl::Instance.deliver_to_most_recent("import x").should be_false
      end
    end

    # #520: a `burl://note/<stable_id>` link is for the burl whose notebook
    # holds the note, so a listener can decline one. A decline is `NAK`,
    # which the sender reads as "nobody took it" and moves on -- newest
    # first still, but only among burls that say yes.
    it "passes over a newer burl that declines and reaches one that accepts" do
      with_instance_db do |older|
        with_scratch_path do |newer|
          Burl::Database.create(newer).close
          declines = ->(_line : String) { false }
          accepts = ->(line : String) { line.starts_with?("note ") }
          listening(older, accepts) do |old_listener|
            listening(newer, declines) do |new_listener|
              File.touch(Burl::Instance.socket_path_for(older), Time.utc - 1.minute)
              File.touch(Burl::Instance.socket_path_for(newer), Time.utc)
              Burl::Instance.deliver_to_most_recent("note burl://note/x").should be_true
              old_listener.take.should eq(["note burl://note/x"])
              # Declined is not queued: asking must not raise a window.
              new_listener.take.should be_empty
            end
          end
        end
      end
    end

    it "is false when every running burl declines" do
      with_instance_db do |path|
        listening(path, ->(_line : String) { false }) do |listener|
          Burl::Instance.deliver_to_most_recent("note burl://note/x").should be_false
          listener.take.should be_empty
        end
      end
    end

    # A vet that raises must not take the listener's fiber down with it,
    # and must not read as a yes.
    it "reads a vet that raises as a decline" do
      with_instance_db do |path|
        boom = ->(_line : String) { raise "vet failed"; true }
        listening(path, boom) do |listener|
          Burl::Instance.deliver_to_most_recent("note burl://note/x").should be_false
          listener.take.should be_empty
          # And the listener still answers afterwards.
          Burl::Instance.holder?(path).should be_true
        end
      end
    end

    # The harness guard asks `.holder?`, which must stay true of a burl
    # whose vet would decline everything else it could be sent.
    it "never vets a ping" do
      with_instance_db do |path|
        listening(path, ->(_line : String) { false }) do |_listener|
          Burl::Instance.holder?(path).should be_true
        end
      end
    end
  end

  # #520: the socket follows the file the app has open, not the file it
  # was launched on. Master's binary, measured: after X -> Y, X answered
  # held and Y answered free.
  # #520, the seat's finding on N2: for a note link, a burl that does
  # not answer in time may be the HOLDER, busy (a big save, a drain, a
  # loaded box). Read as a no, the sender went on to open a second window
  # on that notebook -- the outcome Paul ruled out.
  describe ".deliver_note" do
    it "reports a socket that never answers as busy, not as a decline" do
      with_isolated_cache do
        silent_socket do |path|
          result = Burl::Instance.deliver_note("note burl://note/x", patience: 200.milliseconds)
          result.taken.should be_false
          result.busy.map(&.path).should eq([path])
          # Measured waits for the refusal's span: the first attempt, then
          # the retry. Floors only -- a loaded box is slower, never faster.
          waited = result.busy.first.waited
          waited.size.should eq(2)
          waited[0].should be >= Burl::Instance::EXCHANGE_TIMEOUT - 50.milliseconds
          waited[1].should be >= 150.milliseconds
          result.busy.first.path_hash.should eq("e" * 32)
        end
      end
    end

    it "still reaches an older holder past a silent newer socket" do
      with_instance_db do |held|
        listening(held, ->(line : String) { line.starts_with?("note ") }) do |listener|
          # Every socket the holder owns, one per site since plan 284.
          listener.paths.each { |socket| File.touch(socket, Time.utc - 1.minute) }
          silent_socket do |silent|
            result = Burl::Instance.deliver_note("note burl://note/x", patience: 200.milliseconds)
            result.taken.should be_true
            listener.take.should eq(["note burl://note/x"])
            result.busy.map(&.path).should eq([silent])
          end
        end
      end
    end

    # The control: a burl that answers NAK declined, and is not busy.
    it "does not report a burl that declined as busy" do
      with_instance_db do |path|
        listening(path, ->(_line : String) { false }) do |_listener|
          result = Burl::Instance.deliver_note("note burl://note/x", patience: 200.milliseconds)
          result.taken.should be_false
          result.busy.should be_empty
        end
      end
    end
  end

  describe Burl::Instance::Handoff do
    it "stops answering for the old file and answers for the new one" do
      with_instance_db do |x|
        with_scratch_path do |y|
          Burl::Database.create(y).close
          handoff = Burl::Instance::Handoff.new
          begin
            handoff.follow(x)
            # The presence, so the absences below mean something.
            Burl::Instance.holder?(x).should be_true
            Burl::Instance.holder?(y).should be_false

            handoff.follow(y)
            Burl::Instance.holder?(x).should be_false
            Burl::Instance.holder?(y).should be_true
            handoff.identity.should eq(Burl::Instance.identity(y))
          ensure
            handoff.close
          end
        end
      end
    end

    # The held-files registry bug, seen from the handoff (plan 285
    # backlog). After a rename onto the path, the socket bound for the
    # first inode must go once the database lets its key go: an inode
    # nothing holds can be given to a later file, and a launch of that
    # file would otherwise raise this window. The key goes with the final
    # save, on the first `#replaced?`.
    it "stops answering once the database lets its key go, so a file on a later inode is not handed here" do
      {% unless flag?(:linux) %}
        pending!("reads /proc/self/fd, which only Linux has")
      {% end %}
      with_isolated_cache do
        with_scratch_path do |path|
          db = Burl::Database.create(path)
          handoff = Burl::Instance::Handoff.new
          begin
            handoff.follow(path, db.holding?)
            # The presence, so the absences below mean something.
            Burl::Instance.holder?(path).should be_true

            freed = replace_and_refuse_a_new_connection(db)
            freed_identity = "#{freed[0]}:#{freed[1]}"
            # Asked by identity, which is what a launch of a file on that
            # inode would ask by: no reuse needs to happen.
            Burl::Instance.holder_of?(freed_identity).should be_true
            db.holding?.should be_true
            db.replaced?.should be_true
            db.holding?.should be_false
            handoff.follow(path, db.holding?)
            handoff.identity.should be_nil
            Burl::Instance.holder_of?(freed_identity).should be_false
          ensure
            handoff.close
            db.close
          end
        end
      end
    end

    it "holds nothing once the app has no file" do
      with_instance_db do |x|
        handoff = Burl::Instance::Handoff.new
        begin
          handoff.follow(x)
          Burl::Instance.holder?(x).should be_true
          handoff.follow(nil)
          Burl::Instance.holder?(x).should be_false
          handoff.identity.should be_nil
        ensure
          handoff.close
        end
      end
    end

    # N4: a burl with no file -- the cold-start picker above all -- is
    # still the most recent burl, so an import link must find it. Before,
    # a second link clicked while the picker was up started another burl.
    it "listens as the no-file burl, and gives that up when a file opens" do
      with_instance_db do |x|
        handoff = Burl::Instance::Handoff.new
        no_file = File.join(Burl::Database.lock_dir, Burl::Instance::NO_FILE_SOCKET)
        begin
          handoff.follow(nil)
          Burl::Instance.deliver_to_most_recent("import burl://import/h:1/t").should be_true
          handoff.take.should eq(["import burl://import/h:1/t"])

          handoff.follow(x)
          File.exists?(no_file).should be_false
          Burl::Instance.holder?(x).should be_true
        ensure
          handoff.close
        end
      end
    end

    # One no-file burl at a time: a second keeps its window and binds
    # nothing, and the first still answers.
    it "lets only one burl be the no-file burl" do
      with_isolated_cache do
        first = Burl::Instance::Handoff.new
        second = Burl::Instance::Handoff.new
        begin
          first.follow(nil)
          second.follow(nil)
          Burl::Instance.deliver_to_most_recent("import y").should be_true
          first.take.should eq(["import y"])
          second.take.should be_empty
        ensure
          second.close
          first.close
        end
      end
    end

    # Two windows on one notebook: the second binds nothing while the first
    # answers. It must take the socket when the first stops.
    it "takes a file over once the burl that answered for it has closed" do
      with_instance_db do |x|
        first = Burl::Instance::Handoff.new
        second = Burl::Instance::Handoff.new
        begin
          first.follow(x)
          second.follow(x)
          second.identity.should be_nil # the control: the first holds it
          first.close
          follow_until_bound(second, x)
          second.identity.should eq(Burl::Instance.identity(x))
          Burl::Instance.deliver(x, "open #{x}").should be_true
          second.take.should eq(["open #{x}"])
        ensure
          second.close
          first.close
        end
      end
    end

    it "takes a file over from a burl that died and left its socket" do
      with_instance_db do |x|
        gone = UNIXServer.new(Burl::Instance.socket_path_for(x))
        spawn do
          while socket = gone.accept?
            socket.gets
            socket.puts(Burl::Instance::ACK)
            socket.close
          end
        end
        second = Burl::Instance::Handoff.new
        begin
          second.follow(x)
          second.identity.should be_nil
          gone.close(delete: false) # the file stays, as after a crash
          follow_until_bound(second, x)
          second.identity.should eq(Burl::Instance.identity(x))
        ensure
          second.close
        end
      end
    end

    # The socket file went from under a burl (a cleared cache) and another
    # bound the same name: closing the first must leave the second's.
    it "leaves a socket another burl has bound at its path" do
      with_instance_db do |x|
        first = Burl::Instance::Handoff.new
        second = Burl::Instance::Handoff.new
        begin
          first.follow(x)
          Burl::Instance.socket_paths_for(x).each { |path| File.delete?(path) }
          second.follow(x)
          Burl::Instance.holder?(x).should be_true
          first.close
          Burl::Instance.holder?(x).should be_true
        ensure
          second.close
          first.close
        end
      end
    end

    # Following the same path again must not drop and rebind: a request
    # queued between the two calls would be lost with the old listener.
    it "keeps its queue across a follow of the same file" do
      with_instance_db do |x|
        handoff = Burl::Instance::Handoff.new
        begin
          handoff.follow(x)
          Burl::Instance.deliver(x, "open #{x}").should be_true
          handoff.follow(x)
          handoff.take.should eq(["open #{x}"])
        ensure
          handoff.close
        end
      end
    end
  end

  describe ".holder?" do
    it "is false with nothing listening and true with a listener" do
      with_instance_db do |path|
        # Both arms, because one of them is a filter that might be
        # returning a constant.
        Burl::Instance.holder?(path).should be_false
        listening(path) { |_| Burl::Instance.holder?(path).should be_true }
        Burl::Instance.holder?(path).should be_false
      end
    end

    # **The property the harness guard rests on.** `ui.cr` asks this
    # during a screenshot run precisely so it can refuse; if asking
    # queued an `open`, the refusal would raise the window it exists to
    # avoid raising, one frame later.
    it "does not queue anything, so asking cannot raise a window" do
      with_instance_db do |path|
        listening(path) do |listener|
          Burl::Instance.holder?(path).should be_true
          Burl::Instance.holder?(path).should be_true
          listener.take.should be_empty

          # The control: the same channel does queue an ordinary
          # request, so the empty answer above is about the ping and not
          # about a listener that queues nothing at all.
          Burl::Instance.deliver(path, "open #{path}").should be_true
          listener.take.should eq(["open #{path}"])
        end
      end
    end
  end

  describe ".listen" do
    # **The example that catches the obvious wrong implementation.** A
    # `.listen` that unlinks any existing socket before binding passes
    # every other example here and fails this one by *succeeding*: it
    # rebinds, both processes believe they hold the file, and the first
    # one's socket is orphaned with its process still running.
    it "answers nil when another instance already holds the file" do
      with_instance_db do |path|
        listening(path) do |_|
          # The racing-click case. `nil` rather than a raise, because two
          # clicks racing to open one file is ordinary.
          Burl::Instance.listen(path).should be_nil
        end
      end
    end

    # The other half of that question, and the reason `.bind` connects
    # rather than reading the directory: a socket file with nobody
    # behind it must NOT lock the next burl out. Same file present in
    # both examples, opposite answers, and the only difference is
    # whether anybody is listening.
    it "takes over a socket left behind by a process that died" do
      with_instance_db do |path|
        socket = Burl::Instance.socket_path_for(path)
        Dir.mkdir_p(File.dirname(socket))
        File.write(socket, "")

        listening(path) do |listener|
          # Bound despite the file being in the way, and working.
          Burl::Instance.deliver(path, "open #{path}").should be_true
          listener.take.should eq(["open #{path}"])
        end
      end
    end

    it "queues every request in order and drains rather than peeks" do
      with_instance_db do |path|
        listening(path) do |listener|
          3.times { |i| Burl::Instance.deliver(path, "open #{path} #{i}").should be_true }
          first = listener.take
          first.size.should eq(3)
          first.first.should end_with(" 0")
          first.last.should end_with(" 2")
          # Drained: a caller that takes one and crashes does not replay
          # it forever.
          listener.take.should be_empty
        end
      end
    end

    it "unlinks its socket on close, so the next start binds cleanly" do
      with_instance_db do |path|
        socket = Burl::Instance.socket_path_for(path)
        listening(path) { |_| File.exists?(socket).should be_true }
        File.exists?(socket).should be_false

        # Takeable again afterwards, which is what a person doing
        # open-close-open actually needs.
        listening(path) { |_| File.exists?(socket).should be_true }
      end
    end
  end
end
