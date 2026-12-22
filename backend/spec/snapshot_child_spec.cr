require "./spec_helper"
require "../src/burl/cli"

# Plan 411, SENDSNAPSHOT: Send's snapshot is taken by `burl-backend
# snapshot` in a child process, so the frame keeps drawing. Stub children
# stand in for the process plumbing; the verb itself is run here to show
# its file holds what the in-process snapshot holds. Helpers are prefixed
# `snc_`, since every backend spec shares one binary.

private def snc_stub(body : String, &)
  with_scratch_path(".sh") do |path|
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(path, 0o755)
    yield path
  end
end

private def snc_root(path : String) : String
  db = Burl::Database.open(path)
  begin
    db.merkle.root_hash
  ensure
    db.close
  end
end

describe "Burl::SnapshotChild" do
  it "runs burl-backend snapshot SRC DST and answers when the child succeeds" do
    snc_stub(%(cp "$2" "$3")) do |exe|
      with_scratch_path do |src|
        with_scratch_path do |dst|
          File.write(src, "bytes")
          Burl::SnapshotChild.write!(exe, src, dst)
          File.read(dst).should eq("bytes")
        end
      end
    end
  end

  it "raises the child's own sentence when it refuses" do
    snc_stub("echo 'burl-backend: tracing working -- 1 span(s) sent, 0 dropped' >&2\n" \
             "echo 'burl-backend: /x.burl already exists; snapshot never overwrites' >&2\nexit 1") do |exe|
      expect_raises(Burl::SnapshotChild::Refused, "/x.burl already exists; snapshot never overwrites") do
        Burl::SnapshotChild.write!(exe, "/home.burl", "/x.burl")
      end
    end
  end

  it "raises the reason when tracing fails after it" do
    snc_stub("echo 'burl-backend: /x.burl already exists; snapshot never overwrites' >&2\n" \
             "echo 'burl-backend: tracing failing -- TlsVerifyFailed: x' >&2\nexit 1") do |exe|
      error = expect_raises(Burl::SnapshotChild::Refused) { Burl::SnapshotChild.write!(exe, "/home.burl", "/x.burl") }
      error.message.should eq("/x.burl already exists; snapshot never overwrites")
    end
  end

  it "says unavailable for an executable that is not there" do
    expect_raises(Burl::SnapshotChild::Unavailable) do
      Burl::SnapshotChild.write!("/nonexistent/burl-backend", "/home.burl", "/dest.burl")
    end
  end

  # The point of the child: the scheduler keeps running while it works.
  it "lets other fibers run while the child takes its time" do
    snc_stub(%(sleep 1; cp "$2" "$3")) do |exe|
      with_scratch_path do |src|
        with_scratch_path do |dst|
          File.write(src, "bytes")
          ticks = 0
          done = false
          spawn { until done
            sleep 20.milliseconds; ticks += 1
          end }
          Burl::SnapshotChild.write!(exe, src, dst)
          done = true
          ticks.should be > 20
        end
      end
    end
  end
end

describe "burl-backend snapshot, the verb the child runs (SENDSNAPSHOT)" do
  it "writes a notebook with the same root as the in-process snapshot, every commit included" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo")
      home.save
      notes.create(nil, "Beta", body: "committed, not checkpointed")
      with_scratch_path do |by_verb|
        with_scratch_path do |in_process|
          Burl::CLI.run(["snapshot", home.path, by_verb], IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
          home.publish_snapshot_to(in_process)
          snc_root(by_verb).should eq(snc_root(in_process))
          snc_root(by_verb).should eq(home.merkle.root_hash)
        end
      end
    end
  end
end
