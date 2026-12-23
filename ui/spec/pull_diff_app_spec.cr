require "./spec_helper"
require "../src/burl_ui/*"

# The Pull panel by diff against a real host in this process (plan 247
# slice B; Diff sync review item 6, answered (a)): the payload's count, the
# rebuilding state, the merge preview, and home's history kept on Apply.
#
# Helpers prefixed `upd_`: every UI spec compiles into one binary.
class Burl::UI::App
  def upd_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def upd_code : String
    @pull_code_field.text
  end

  def upd_rebuilding? : Bool
    @pull_rebuilding
  end

  def upd_destination : String?
    @pull_destination
  end

  def upd_check_and_fetch! : Nil
    pull_check!
    @pull_stage.should eq("related")
    pull_fetch!
  end

  # Runs the fetch's fiber to its end, then the frame loop's handoff,
  # which opens the merge preview.
  def upd_finish_pull! : Nil
    deadline = Time.monotonic + 30.seconds
    until @pull_done
      raise "the pull never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    @pull_failed.should be_nil
    pull_handoff?.should be_true
    @mode.should eq(Mode::MergePreview)
  end
end

private def upd_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

# Home serving, a desk that is a snapshot of home open in an App, and a
# line home wrote after the snapshot. The config dir is a scratch one, so
# no pin or recent host reaches the real one.
private def upd_pair(&)
  base = File.tempname("burl-pull-ui-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      log = notes.create(nil, "Log", body: (1..30).map { |i| "line #{i}" }.join('\n'))
      home.save
      with_test_dir do |dir|
        desk_path = File.join(dir, "desk.burl")
        home.publish_snapshot_to(desk_path)
        notes.append_body(log.id, "written at home")
        home.save
        desk = Burl::Database.open(desk_path)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          app = Burl::UI::App.new(Burl::Notes.new(desk.db), desk)
          app.upd_fields!(host.base_url, gate.code)
          yield app, desk, host
        ensure
          host.close
          desk.close
        end
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

describe "the Pull panel by diff" do
  # Predicted: the pull goes by diff and passes through the rebuilding
  # state; Apply lands home's line and keeps home's history here.
  it "pulls by diff, rebuilds the copy, and keeps home's history on Apply" do
    upd_pair do |app, desk, _host|
      app.upd_check_and_fetch!
      app.upd_finish_pull!
      app.upd_rebuilding?.should be_true
      # The file is a rebuilt one: it names the home roots it carries.
      dest = app.upd_destination.not_nil!
      pulled = Burl::Database.open_reader(dest, query_only: false, checkpoint_on_close: false, read_only: true)
      begin
        pulled.db.scalar("SELECT count(*) FROM sync_peer_roots WHERE scope = ?", Burl::SyncExchange::PULLED_SCOPE)
          .as(Int64).should be > 0
      ensure
        pulled.close
      end
      app.apply_merge_preview!
      upd_body(desk, "Log").should contain("written at home")
      desk.db.scalar("SELECT count(*) FROM sync_peer_roots WHERE scope = ?", Burl::SyncExchange::TREE_SCOPE)
        .as(Int64).should be > 0
    end
  end

  it "pulls from an address typed without http://" do
    upd_pair do |app, desk, host|
      app.upd_fields!(host.base_url.lchop("http://"), app.upd_code)
      app.upd_check_and_fetch!
      app.upd_finish_pull!
      app.apply_merge_preview!
      upd_body(desk, "Log").should contain("written at home")
    end
  end

  # Predicted: a home without the route sends its whole snapshot, the panel
  # never shows the rebuilding state, and Apply still lands the line.
  it "fetches the whole snapshot from a host without the route" do
    upd_pair do |app, desk, host|
      host.sync_enabled = false
      app.upd_check_and_fetch!
      app.upd_finish_pull!
      app.upd_rebuilding?.should be_false
      app.apply_merge_preview!
      upd_body(desk, "Log").should contain("written at home")
      desk.db.scalar("SELECT count(*) FROM sync_peer_roots").as(Int64).should eq(0)
    end
  end
end
