# A phone, from a shell (plan 1629, ROUTER-5's real-display pass): it asks a router notebook to pair with its own key
# and waits for the answer, and it reads /roots signed, to show what the router says to it. Built from the backend's own
# `Serve::Client`, so it speaks what a phone speaks. Keys are unencrypted files made by ssh-keygen; no agent.
require "./src/burl"
require "./src/burl/serve"
require "./src/burl/router/control"

def root_of(key : String, name : String) : Burl::Identity::Root
  Burl::Identity::Root.from_pub("#{key}.pub", name).not_nil!
end

def base_for(name : String) : String
  "http://127.0.0.1:#{ENV["PORT"]}/n/#{name}"
end

signer_store = Burl::Identity::Store.new(File.join(Dir.tempdir, "phone-signer-#{Process.pid}"), nil)

case ARGV[0]?
when "setup" # setup HOME_KEY: this machine's identity, as the person who runs the router
  root = root_of(ARGV[1], "desk")
  Burl::Identity::Config.new(root).save!(Burl::Paths.config_dir)
  puts "identity.json: #{root.fingerprint}"
when "ask" # ask NOTEBOOK PHONE_KEY PHONE_NAME: leave a waiting request, then say how it was answered
  notebook, key, name = ARGV[1], ARGV[2], ARGV[3]
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  root = root_of(key, name)
  base = base_for(notebook)
  # The host key /host proves, as a phone passes it (plan 2622): the accepted answer may carry a statement for it.
  met = Burl::Serve::Client.identify(base, code)
  home = Burl::Serve::Client.pair_home(base, code, met: met)
  # The word a person would read off the router window, typed for them.
  checked = home.confirm(Burl::Identity::Words.list(home.fingerprint).not_nil![home.position]).not_nil!
  ticket = Burl::Serve::Client.pair_request(base, signer_store.signer(root), checked, met.public_key)
  puts "asked #{ticket.id}"
  STDOUT.flush
  300.times do
    answer = Burl::Serve::Client.pair_poll(base, ticket, root.fingerprint)
    if answer.status != "waiting"
      puts answer.status
      exit 0
    end
    sleep 0.5.seconds
  end
  puts "timed out"
when "roots" # roots NOTEBOOK PHONE_KEY: what the router says to this key's signed read
  notebook, key = ARGV[1], ARGV[2]
  root = root_of(key, "phone")
  base = base_for(notebook)
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  host = Burl::Serve::Client.identify(base, code)
  credential = Burl::Serve::Client::Signed.new(signer_store.signer(root), host.fingerprint)
  begin
    Burl::Serve::Client.roots(base, credential)
    puts "200"
  rescue ex : Burl::Serve::Client::Refused
    puts "#{ex.status} #{ex.refusal}"
  rescue ex
    # Anything else, in one line the pass can read: a refusal is an answer, this is a phone that got none.
    puts "error #{ex.class}: #{ex.message.to_s.lines.first?}"
  end
when "titles" # titles NOTEBOOK: the notes a phone can ask a fork of, as the router lists them (plan 1702: always allowed)
  notebook = ARGV[1]
  base = base_for(notebook)
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  host = Burl::Serve::Client.identify(base, code)
  puts Burl::Serve::Client.titles(base, code, host).map(&.title).join("|")
when "fork" # fork NOTEBOOK TITLE: pull a fork of one note, which leaves a held fork at home
  notebook, title = ARGV[1], ARGV[2]
  base = base_for(notebook)
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  host = Burl::Serve::Client.identify(base, code)
  row = Burl::Serve::Client.titles(base, code, host).find { |each| each.title == title } || (puts "no note titled #{title}"; exit 1)
  path = File.join(Dir.tempdir, "phone-fork-#{Process.pid}.burl")
  File.delete?(path)
  begin
    forked = Burl::Serve::Client.fork(base, code, row.id, path)
    puts "forked #{forked.copy_id}"
  rescue ex : Burl::Serve::Client::Refused
    puts "#{ex.status} #{ex.refusal}"
  ensure
    File.delete?(path)
  end
when "seed" # seed FILE TITLE: a note in a closed notebook file, so a phone has something to pull a fork of
  file, title = ARGV[1], ARGV[2]
  home = Burl::Database.open(file)
  begin
    Burl::Notes.new(home.db).create(nil, title, body: title)
    home.save
  ensure
    home.close
  end
  puts "seeded #{title}"
when "push" # push NOTEBOOK ROOT_TITLE NEW_TITLE: pull a fork of ROOT_TITLE, make a note in it, send it home, as a phone's Sync does
  notebook, root_title, title = ARGV[1], ARGV[2], ARGV[3]
  base = base_for(notebook)
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  path = File.join(Dir.tempdir, "phone-copy-#{Process.pid}.burl")
  File.delete?(path)
  begin
    host = Burl::Serve::Client.identify(base, code)
    row = Burl::Serve::Client.titles(base, code, host).find { |each| each.title == root_title } || (puts "no note titled #{root_title}"; exit 1)
    Burl::Serve::Client.fork(base, code, row.id, path)
    copy = Burl::Database.open(path)
    begin
      notes = Burl::Notes.new(copy.db)
      root = notes.all.find { |note| note.title == root_title } || raise "the fork has no #{root_title}"
      notes.create(root.id, title, body: title)
      copy.save
    ensure
      copy.close
    end
    Burl::Serve::Client.send(base, code, path)
    puts "200"
  rescue ex : Burl::Serve::Client::Refused
    puts "#{ex.status} #{ex.refusal}"
  ensure
    File.delete?(path)
  end
when "control" # control COMMAND NOTEBOOK: what the router service answers, as one JSON line
  puts Burl::Router::Control::Client.new(timeout: 30.seconds).call(ARGV[1], {"name" => ARGV[2]}).to_json
when "browser" # browser NOTEBOOK: a browser signs in with the code (plan 2583, PF5), then says what it can read
  # Only ever at base_for: the service this check started itself, on 127.0.0.1. It prints the code it used, "waiting" and
  # the status of its first read, "allowed" once /burl answers it, and "signed out <status>" once /burl stops answering it after that.
  notebook = ARGV[1]
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("show-code", {"name" => notebook})["code"].as_s
  base = base_for(notebook)
  cookie = Burl::Serve::Host.session_cookie_name("/n/#{notebook}")
  response = HTTP::Client.post("#{base}/session", form: {"code" => code})
  token = response.cookies[cookie]?.try(&.value) || (puts "no sign-in: #{response.status_code}"; exit 1)
  headers = HTTP::Headers{"Cookie" => "#{cookie}=#{token}"}
  read = -> { HTTP::Client.get("#{base}/burl", headers: headers).status_code }
  puts "code #{code}"
  puts "waiting"
  puts "read #{read.call}"
  STDOUT.flush
  allowed = false
  1200.times do
    status = read.call
    if !allowed && status == 200
      allowed = true
      puts "allowed"
      STDOUT.flush
    elsif allowed && status != 200
      puts "signed out #{status}"
      exit 0
    end
    sleep 0.5.seconds
  end
  puts "timed out"
else
  STDERR.puts "usage: phone setup HOME_KEY | ask NOTEBOOK KEY NAME | roots NOTEBOOK KEY | titles NOTEBOOK | fork NOTEBOOK TITLE | seed FILE TITLE | push NOTEBOOK ROOT_TITLE NEW_TITLE | control COMMAND NOTEBOOK | browser NOTEBOOK"
  exit 2
end
