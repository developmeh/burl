require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# `burl-backend send` of a copy that has a file by name alone, to a host
# that does not say it keeps files: nothing is sent without `--anyway`.
# Helpers are prefixed `soh_`.

private def soh_note(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |n| n.title == title }
end

# Home serving, and a copy of it with one new note. The copy holds
# contents for none of its files (`:names`), all of them (`:whole`), or
# all but one (`:some`).
private def soh_send(holds : Symbol, keeps : Bool, flags : Array(String) = [] of String, &)
  config = File.tempname("burl-soh-config")
  Dir.mkdir_p(config)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = config
  begin
    with_test_db do |home|
      with_scratch_path do |path|
        plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
        Burl::Attachments.new(home.db).add(plan.id, "kept.bin", "kept words".to_slice)
        home.save
        holds == :whole ? home.publish_snapshot_to(path) : home.publish_stripped_snapshot_to(path)
        copy = Burl::Database.open(path)
        begin
          made = Burl::Notes.new(copy.db).create(nil, "Made in the copy", body: "sent home")
          Burl::Attachments.new(copy.db).add(made.id, "new.bin", "new words".to_slice) if holds == :some
          copy.save
        ensure
          copy.close
        end
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
        host.says_keeps_files = keeps
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          stdout, stderr = IO::Memory.new, IO::Memory.new
          args = ["send", path, host.base_url, "--code=#{gate.code}"] + flags
          status = Burl::CLI.run(args, stdout, stderr)
          yield status, stderr.to_s, !soh_note(home, "Made in the copy").nil?
        ensure
          host.close
        end
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(config)
  end
end

describe "burl-backend send of a copy with a file by name alone" do
  {:names, :some}.each do |holds|
    it "sends nothing to an older host, and says how to go on (#{holds})" do
      soh_send(holds, keeps: false) do |status, stderr, arrived|
        status.should_not eq(Burl::CLI::OK)
        stderr.should contain("#{Burl::Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent.")
        stderr.should contain("--anyway=true")
        arrived.should be_false
      end
    end
  end

  it "sends with --anyway=true" do
    soh_send(:names, keeps: false, flags: ["--anyway=true"]) do |status, stderr, arrived|
      {status, stderr, arrived}.should eq({Burl::CLI::OK, "", true})
    end
  end

  it "sends without asking to a host that keeps files" do
    soh_send(:names, keeps: true) do |status, stderr, arrived|
      {status, stderr, arrived}.should eq({Burl::CLI::OK, "", true})
    end
  end

  it "sends a full copy to an older host without asking" do
    soh_send(:whole, keeps: false) do |status, stderr, arrived|
      {status, stderr, arrived}.should eq({Burl::CLI::OK, "", true})
    end
  end
end
