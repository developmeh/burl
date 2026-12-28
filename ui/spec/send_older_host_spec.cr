require "./spec_helper"
require "../src/burl_ui/app"
require "./support/key_input_stub"

# The Serve panel's Send of a notebook that has a file by name alone, to a
# host that does not say it keeps files. Helpers are prefixed `usn_`.

class Burl::UI::App
  def usn_fields!(url : String, code : String) : Nil
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def usn_stage : String
    @send_stage
  end

  def usn_error : String?
    @send_error
  end

  def usn_place : {String, String}
    send_place
  end

  # A press on the Send button's place, as `serve_button` runs it.
  def usn_press_place! : Nil
    @actions[send_place[1]].call
  end

  # One frame of the Serve panel's keys with `chord` going down.
  def usn_key!(chord : String) : Nil
    keys, held = km_chord(chord)
    @key_input = KmStubInput.new(keys, held)
    update_serve
    @key_input = nil
  end

  def usn_finish! : Nil
    deadline = Time.monotonic + 20.seconds
    until @send_done
      raise "the send never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    send_handoff!
  end
end

private def usn_arrived?(db : Burl::Database) : Bool
  Burl::Notes.new(db.db).all.any? { |n| n.title == "Made in the copy" }
end

# Home serving, and an App on a copy of it with one new note, its files
# by name alone unless `whole`.
private def usn_app(whole : Bool = false, keeps : Bool = false, &)
  config = File.tempname("burl-usn-config")
  Dir.mkdir_p(config)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = config
  begin
    with_test_db do |home|
      with_test_dir do |dir|
        plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
        Burl::Attachments.new(home.db).add(plan.id, "kept.bin", "kept words".to_slice)
        home.save
        path = File.join(dir, "copy.burl")
        whole ? home.publish_snapshot_to(path) : home.publish_stripped_snapshot_to(path)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
        host.says_keeps_files = keeps
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        copy = Burl::Database.open(path)
        begin
          Burl::Notes.new(copy.db).create(nil, "Made in the copy", body: "sent home")
          copy.save
          app = Burl::UI::App.new(Burl::Notes.new(copy.db), copy)
          app.action_failure_io = IO::Memory.new
          app.usn_fields!(host.base_url, gate.code)
          app.send_check!
          app.usn_error.should be_nil
          yield app, home, host
        ensure
          copy.close
          host.close
        end
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(config)
  end
end

private def usn_send(app : Burl::UI::App, anyway : Bool = false) : Nil
  app.send_now!(anyway: anyway)
  app.usn_finish!
end

private USN_SAID = "#{Burl::Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent."

describe "the Serve panel's Send of a notebook with a file by name alone" do
  it "stops before an older host, and sends on Send anyway, that once" do
    usn_app do |app, home, _host|
      usn_send(app)
      {app.usn_stage, app.usn_error}.should eq({"older", USN_SAID})
      usn_arrived?(home).should be_false

      usn_send(app, anyway: true)
      {app.usn_stage, app.usn_error}.should eq({"ask", nil})
      usn_arrived?(home).should be_true

      app.send_check!
      usn_send(app)
      app.usn_stage.should eq("older")
    end
  end

  it "sends nothing on a second press where Send now was" do
    usn_app do |app, home, _host|
      app.usn_place.should eq({"Send now", "send-now"})
      app.usn_press_place!
      app.usn_finish!
      app.usn_place.should eq({"Cancel", "send-cancel"})

      app.usn_press_place!
      {app.usn_stage, app.usn_error}.should eq({"ask", USN_SAID})
      app.usn_place.should eq({"Send", "send-check"})
      app.usn_press_place!
      {app.usn_stage, app.usn_error}.should eq({"related", nil})
      usn_arrived?(home).should be_false
    end
  end

  it "takes Enter as Cancel after the stop" do
    {"Enter", "KpEnter"}.each do |chord|
      usn_app do |app, home, _host|
        usn_send(app)
        app.usn_key!(chord)
        {app.usn_stage, app.usn_error}.should eq({"ask", USN_SAID})
        usn_arrived?(home).should be_false
      end
    end
  end

  it "asks the host at the send, not at the check" do
    usn_app(keeps: true) do |app, home, host|
      host.says_keeps_files = false
      usn_send(app)
      app.usn_stage.should eq("older")
      usn_arrived?(home).should be_false
    end
  end

  it "sends to a host that keeps files" do
    usn_app(keeps: true) do |app, home, _host|
      usn_send(app)
      app.usn_error.should be_nil
      usn_arrived?(home).should be_true
    end
  end

  it "sends a full notebook to an older host" do
    usn_app(whole: true) do |app, home, _host|
      usn_send(app)
      app.usn_error.should be_nil
      usn_arrived?(home).should be_true
    end
  end
end
