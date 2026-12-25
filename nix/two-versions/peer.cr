# The other side of a sync, from a shell: a phone, or a second computer that pairs, pulls and sends as the Serve panel
# does. `run.nix` compiles this one file into each version's tree, so each version speaks with its own client, and
# drive.sh sets the versions against each other. Keys are files with no passphrase; no ssh-agent.
require "./src/burl"
require "./src/burl/serve"
require "./src/burl/phone_engine"
require "./src/burl/phone_conflicts"
require "./src/burl/phone_pair"

alias Client = Burl::Serve::Client

def root_of(key : String) : Burl::Identity::Root
  Burl::Identity::Root.from_pub("#{key}.pub", File.basename(key)).not_nil!
end

def signer(key : String) : Burl::Identity::Signs
  Burl::Identity::Store.new(Burl::Paths.config_dir, nil).signer(root_of(key))
end

def with_file(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

def note(notes : Burl::Notes, title : String) : Burl::Note
  notes.all.find { |each| each.title == title } || raise "no note titled #{title}"
end

# The word a person reads on home's screen, typed for them.
def word_of(home : Client::PairHome) : String
  Burl::Identity::Words.list(home.fingerprint).not_nil![home.position]
end

# Polls every half second for up to a minute.
def until_answered(& : -> String) : String
  120.times do
    status = yield
    return status unless status == "waiting"
    sleep 0.5.seconds
  end
  "expired"
end

# A second computer, in the panel's order (ui/src/burl_ui/app_pair_check.cr, app_pair.cr, app_pull.cr, app_send.cr).
module Desk
  def self.pair(file : String, url : String, code : String, key : String) : String
    identity, _ = Client.authenticate(url, code, pin: false)
    Client.require_offered_key!(url, identity)
    # 1.84's takes no computer that was met before.
    home = {% if Burl::Serve::Client.has_constant?("Expected") %} Client.pair_home(url, code, met: identity) {% else %} Client.pair_home(url, code) {% end %}
    checked = home.confirm(word_of(home)).not_nil!
    Client.check_statement!(home, identity.public_key)
    Burl::Serve::KnownHosts.check!(url, identity.fingerprint)
    ticket = Client.pair_request(url, signer(key), checked, identity.public_key)
    me = root_of(key)
    with_file(file) do |db, _|
      Client.record_asked!(db.db, me, ticket)
      until_answered do
        answer = Client.pair_poll(url, ticket, me.fingerprint)
        if answer.status == "accepted"
          Client.record_accepted!(db.db, me, ticket, answer.home_half.not_nil!)
          met = Client::Identity.new(Bytes.empty, identity.fingerprint, ticket.home.name, ticket.notebook,
            identity.public_key, answer.statement || ticket.statement)
          Burl::Serve::KnownHostKeys.meet!(url, met, ticket.home)
          db.save
        end
        answer.status
      end
    end
  end

  # This computer's signature, over the host key it pinned.
  private def self.credential(url : String, key : String) : Client::Signed
    pinned = Burl::Serve::KnownHosts.fingerprint_for(Burl::Serve::KnownHosts.host_of(url).not_nil!) || raise "nothing pinned"
    Client::Signed.new(signer(key), pinned)
  end

  # The roots the host is trusted under: its key line's, or every linked computer's.
  private def self.roots(db : Burl::Database, url : String, key : String) : Array(Burl::Identity::Root)
    if fingerprint = Burl::Serve::KnownHostKeys.entry_for(Burl::Serve::KnownHosts.host_of(url).not_nil!).try(&.root)
      return Burl::Identity.root_held(db.db, fingerprint).try { |root| [root] } || [] of Burl::Identity::Root
    end
    Burl::Identity::Link.machines(db.db, root_of(key).fingerprint).select(&.state.linked?).compact_map do |machine|
      Burl::Identity.root_held(db.db, machine.fingerprint)
    end
  end

  def self.pull(file : String, url : String, destination : String, key : String) : String
    with_file(file) do |db, _|
      signed = credential(url, key)
      identity, verdict = Client.authenticate(url, signed, roots: roots(db, url, key))
      answer = Client.roots(url, signed, identity)
      Burl::Import.shared_base(db, answer.roots.map(&.hash))
      got = Client.pull_by_diff(db, url, signed, identity, answer, destination)
      return "pulled the changes, #{verdict}" if got && got.size
      Client.fetch(url, signed, destination, identity: identity)
      "pulled the whole file, #{verdict}"
    end
  end

  def self.send(file : String, url : String, key : String) : String
    with_file(file) do |db, _|
      signed = credential(url, key)
      identity, verdict = Client.authenticate(url, signed, roots: roots(db, url, key))
      answer = Client.roots(url, signed, identity)
      Burl::Import.shared_base(db, answer.roots.map(&.hash), "Nothing was sent")
      held = answer.roots.map(&.hash).uniq!.select { |hash| db.merkle.object_kind(hash) }
      sent = answer.sync_up ? Client.send_up(url, signed, db, held, proved: identity) : nil
      return "sent the changes, #{verdict}, #{sent.conflict_count} conflict(s)" if sent
      whole = Burl::PrivateTemp.within(Dir.tempdir, "send.burl", "burl-send") do |snapshot|
        db.publish_snapshot_to(snapshot)
        Client.send(url, signed, snapshot, proved: identity)
      end
      "sent the whole file, #{verdict}, #{whole.conflict_count} conflict(s)"
    end
  end
end

# A phone, in the app's order: Connect, the word, the request, the first pull with the same code, then Allow.
module Phone
  def self.add(store : String, url : String, code : String, title : String, key : String) : String
    Burl::PhoneEngine.home!(store)
    dir = File.join(store, "notebook")
    connected = Burl::PhoneEngine.connect(url, code, store, signer(key), dir)
    if stop = connected.stop
      return "stopped: #{stop}"
    end
    checking = connected.checking || return "nothing to check: #{connected.problem}"
    asking = Burl::PhoneEngine.pair_send(checking, word_of(checking.home), signer(key)) || return "the word did not match"
    row = Client.titles(url, code, Client.identify(url, code)).find { |each| each.title == title } || return "no note titled #{title}"
    Dir.mkdir_p(dir)
    Burl::PhoneEngine.pull_first(url, code, row.id, File.join(dir, "phone.burl"))
    File.write(File.join(dir, "note-id"), row.id)
    until_answered { Burl::PhoneEngine.pair_poll(store, dir, asking, signer(key)) }
  end

  # What the person does on the conflicts sheet with an answer an older app
  # kept in the copy: takes it.
  def self.take(store : String, title : String) : String
    engine = Burl::PhoneEngine.open(File.join(store, "notebook", "phone.burl"), "pixel", store)
    begin
      engine.publish(File.join(store, "pages"))
      id = note(Burl::Notes.new(engine.db.db), title).id
      kept = engine.conflicts(id).select { |line| line.versions.first.origin == "kept" }
      kept.each { |line| engine.answer_conflict(id, line.line, 1) }
      "took #{kept.size} kept answer(s)"
    ensure
      engine.close
    end
  end

  # Change home's address, before anything is synced.
  def self.move(store : String, url : String, key : String) : String
    "home's address: #{Burl::PhoneEngine.move_address(File.join(store, "notebook"), store, url, signer(key))}"
  end

  def self.sync(store : String, url : String, key : String, option : Int32?, title : String) : String
    dir = File.join(store, "notebook")
    engine = Burl::PhoneEngine.open(File.join(dir, "phone.burl"), "pixel", store)
    begin
      # The app draws the pages before a person can answer on one.
      engine.publish(File.join(store, "pages"))
      option.try { |picked| engine.answer(note(Burl::Notes.new(engine.db.db), title).id, 0, picked, true) }
      done = engine.sync(url, Burl::PhoneEngine.credential(dir, store, signer(key), url), File.read(File.join(dir, "note-id")),
        home: Burl::PhoneEngine.paired(dir, store).try(&.home_root))
      "sent #{done.answers} answer(s), #{done.forked ? "pulled" : "nothing new to pull"}"
    ensure
      engine.close
    end
  end
end

begin
  case ARGV[0]?
  when "identity" # identity KEY: this computer's own key
    Burl::Identity::Config.new(root_of(ARGV[1])).save!(Burl::Paths.config_dir)
  when "seed" # seed FILE
    with_file(ARGV[1]) do |db, notes|
      active = notes.create(nil, "Active", body: "first line")
      notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
      db.save
    end
  when "questions" # questions FILE: five more, "Question 2" to "Question 6", one for each later round of a scenario
    with_file(ARGV[1]) do |db, notes|
      active = note(notes, "Active")
      (2..6).each { |n| notes.create(active.id, "Question #{n}", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n") }
      db.save
    end
  when "edit" # edit FILE TEXT: adds a line to Active
    with_file(ARGV[1]) do |db, notes|
      active = note(notes, "Active")
      notes.set_body(active.id, "#{active.body}\n#{ARGV[2]}")
      db.save
    end
  when "replay" # replay FILE: what the window and burl-mcp do with the write log when they open a notebook
    with_file(ARGV[1]) do |db, _|
      puts "replayed #{Burl::WriteLog.replay!(db.db)}"
      db.save
    end
  when "twin" # twin FILE TITLE: a note under Active at a sort key another file may also use
    with_file(ARGV[1]) do |db, notes|
      made = notes.create(note(notes, "Active").id, ARGV[2])
      db.db.exec("UPDATE notes SET sort_key = 'zz' WHERE id = ?", made.id)
      db.merkle.rebuild!
      db.save
    end
  when "body" # body FILE TITLE
    with_file(ARGV[1]) { |_, notes| puts note(notes, ARGV[2]).body }
  when "pair"  then puts Desk.pair(ARGV[1], ARGV[2], ARGV[3], ARGV[4])                                       # pair FILE URL CODE KEY
  when "pull"  then puts Desk.pull(ARGV[1], ARGV[2], ARGV[3], ARGV[4])                                       # pull FILE URL DESTINATION KEY
  when "send"  then puts Desk.send(ARGV[1], ARGV[2], ARGV[3])                                                # send FILE URL KEY
  when "add"   then puts Phone.add(ARGV[1], ARGV[2], ARGV[3], ARGV[4], ARGV[5])                              # add STORE URL CODE TITLE KEY
  when "phone" then puts Phone.sync(ARGV[1], ARGV[2], ARGV[3], ARGV[4]?.try(&.to_i), ARGV[5]? || "Question") # phone STORE URL KEY [OPTION [TITLE]]
  when "take"  then puts Phone.take(ARGV[1], ARGV[2])                                                        # take STORE TITLE
  when "move"  then puts Phone.move(ARGV[1], ARGV[2], ARGV[3])                                               # move STORE URL KEY
  else
    abort "peer: what to do is #{ARGV[0]?.inspect}, which this does not know"
  end
rescue ex
  # What this version tells its person: one line, and a failing exit.
  puts "#{ex.class}: #{ex.message}"
  exit 1
end
