require "./spec_helper"
require "../src/burl_ui/*"

# What Pull, Sync and Send say when a note's id is not 32 hex characters:
# the sentence that names the note and what to do, whole. The errors are the
# ones the client raises against a host on loopback.
#
# Helpers prefixed `oiw_`: every UI spec compiles into one binary.

private OIW_SENTENCE = %(The note "Theirs" has an id that burl did not make, so nothing was brought in. ) +
                       "On the computer it came from: copy its text to a new note, delete the old one, empty Deleted, and try again."

class Burl::UI::App
  # Pull as its buttons do it, to the end of the fetch, and what it says.
  def oiw_pull(url : String, code : String) : String?
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
    pull_check!
    @pull_stage.should eq("related")
    pull_fetch!
    deadline = Time.monotonic + 30.seconds
    until @pull_done
      raise "the pull never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    @pull_failed
  end

  def oiw_sync_said(url : String, ex : Exception) : String
    sync_get_failure(url, ex)
  end

  def oiw_send_said(url : String, ex : Exception) : String
    send_failure_text(url, ex)
  end
end

# One host key for both hosts: they are at one address, which is pinned.
private def oiw_serving(db : Burl::Database, key : Burl::Serve::HostKey, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(db, gate, log: nil, host_key: key, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    yield host.base_url, gate
  ensure
    host.close
  end
end

# A notebook, and a snapshot of it that then took "Theirs", whose id has
# another shape. Both, the config folder and what a pull makes beside the
# notebook are in one scratch folder.
private def oiw_pair(&)
  base = File.tempname("burl-outside-id-words")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    mine = Burl::Database.create(File.join(base, "mine.burl"))
    begin
      Burl::Notes.new(mine.db).create(nil, "Top", body: "top")
      mine.save
      path = File.join(base, "theirs.burl")
      mine.publish_snapshot_to(path)
      theirs = Burl::Database.open(path)
      begin
        note = Burl::Notes.new(theirs.db).create(nil, "Theirs", body: "one")
        theirs.db.exec("UPDATE notes SET stable_id = ? WHERE id = ?", "Q" * 32, note.id).rows_affected.should eq(1)
        theirs.merkle.rebuild!
        theirs.save
        yield mine, theirs
      ensure
        theirs.close
      end
    ensure
      mine.close
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

private def oiw_raised(&) : Exception
  yield
  raise "nothing was raised"
rescue ex
  ex
end

describe "a note whose id is not 32 hex characters, in the window's words" do
  it "is named with what to do in Pull's, Sync's and Send's error line" do
    oiw_pair do |mine, theirs|
      app = Burl::UI::App.new(Burl::Notes.new(mine.db), mine)
      key = Burl::Serve::HostKey.generate
      oiw_serving(theirs, key) do |url, gate|
        app.oiw_pull(url, gate.code).should eq(OIW_SENTENCE)

        # Sync asks the same call for their copy, and words its error itself.
        code = gate.code
        identity, _ = Burl::Serve::Client.authenticate(url, code)
        answer = Burl::Serve::Client.roots(url, code, identity)
        copy = File.join(File.dirname(theirs.path), "copy.burl")
        by_diff = oiw_raised { Burl::Serve::Client.pull_by_diff(mine, url, code, identity, answer, copy) }
        app.oiw_sync_said(url, by_diff).should eq(OIW_SENTENCE)
        whole = oiw_raised { Burl::Serve::Client.fetch(url, code, copy, identity: identity) }
        app.oiw_sync_said(url, whole).should eq(OIW_SENTENCE)
        File.exists?(copy).should be_false
      end

      oiw_serving(mine, key) do |url, gate|
        refused = oiw_raised { Burl::Serve::Client.send(url, gate.code, theirs.path) }
        where = url.sub("http://", "")
        app.oiw_send_said(url, refused).should eq("Send rejected by #{where}: #{OIW_SENTENCE}")
      end
    end
  end
end
