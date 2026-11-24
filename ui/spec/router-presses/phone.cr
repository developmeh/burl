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
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("code", {"name" => notebook})["code"].as_s
  root = root_of(key, name)
  base = base_for(notebook)
  home = Burl::Serve::Client.pair_home(base, code)
  ticket = Burl::Serve::Client.pair_request(base, code, signer_store.signer(root), home)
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
  code = Burl::Router::Control::Client.new(timeout: 30.seconds).call("code", {"name" => notebook})["code"].as_s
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
else
  STDERR.puts "usage: phone setup HOME_KEY | ask NOTEBOOK KEY NAME | roots NOTEBOOK KEY"
  exit 2
end
