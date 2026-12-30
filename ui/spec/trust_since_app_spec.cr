require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 3080: a trust level that changed since Identity was last opened is
# said in the footer when the window opens the notebook, and again when
# identity rows land while it is open. This machine's key is a fresh
# ssh-keygen key with no passphrase in a throwaway HOME; studio-mac and the
# people sign with raw keys. Helpers are prefixed `tsa`, since every ui spec
# shares one binary.

# The windows an example used. Each one's reads end before its notebook is
# closed (`#tsa_notebook`): opening Identity can start one too.
private TSA_WINDOWS = [] of Burl::UI::App

class Burl::UI::App
  def tsa_refresh! : Nil
    tsa_refresh_only!
    @jobs.drain
  end

  def tsa_refresh_only! : Nil
    TSA_WINDOWS << self
    refresh_seen!
  end

  def tsa_status : String
    @link_status.to_s
  end

  def tsa_quiet! : Nil
    @link_status = nil
  end

  def tsa_since : Array(String)
    trust_since.map(&.row_text)
  end

  def tsa_hold! : Nil
    @jobs.hold(TRUST_SINCE_JOB)
  end

  def tsa_release! : Nil
    @jobs.release(TRUST_SINCE_JOB)
    @jobs.drain
  end

  def tsa_busy? : Bool
    @jobs.busy?(TRUST_SINCE_JOB)
  end

  # A read of `db` lands, asked at a stamp of its own.
  def tsa_land!(db : Burl::Database, read : Array(Burl::Identity::TrustChanges::Change)?) : Nil
    trust_since_landed!(db, "a stamp no file has", @trust_since_turn, read)
  end

  def tsa_open_identity! : Nil
    TSA_WINDOWS << self
    run_script("identity-machines")
  end

  # The look in its two halves, as `#trust_look!` makes it: what Identity
  # will draw is read, then kept.
  def tsa_look_read(home : String)
    trust_look_read(home) { }
  end

  def tsa_look_read(home : String, &)
    trust_look_read(home) { yield }
  end

  # A frame of Identity with `room` pixels under Other people's heading:
  # what the plan draws is kept as seen, as `#draw_people_section` does
  # it. Lines are `width` characters wide. Answers the marks and lines
  # drawn, and the line that counts the rest.
  def tsa_frame!(room : Int32 = 100_000, width : Int32 = 1000) : Array(String)
    plan = trust_look_plan(room)
    said = plan.people.compact_map { |person| people_row_mark(person).try { |mark| "#{person.name}: #{mark}" } }
    drawn = plan.people.compact_map { |person| person.fingerprint if people_row_mark(person) }
    plan.unlisted.each do |change|
      text, readable = trust_look_line(change, width, &.size)
      drawn << change.subject if readable
      said << text
    end
    said << trust_look_more(plan.more) if plan.more > 0
    trust_look_drawn!(drawn)
    said
  end

  # The same for the list drawn when this machine's key is ended.
  def tsa_frame_ended!(room : Int32 = 100_000, width : Int32 = 1000) : Array(String)
    plan = trust_look_plan_ended(room)
    drawn = [] of String
    said = plan.unlisted.map do |change|
      text, readable = trust_look_line(change, width, &.size)
      drawn << change.subject if readable
      text
    end
    said << trust_look_more(plan.more) if plan.more > 0
    trust_look_drawn!(drawn)
    said
  end

  # What the machines step draws in a box `room` tall: the linked
  # machines' rows, and the lines of what changed under Other people.
  def tsa_box(room : Int32) : {Int32, Array(String), Int32}
    layout = link_machines_layout(room)
    plan = trust_look_plan(trust_look_room(layout.under))
    {layout.machines, plan.unlisted.map(&.row_text), plan.more}
  end

  def tsa_held(ended : Bool = false) : Int32
    trust_look_held(ended)
  end

  # Esc, and the frame after it.
  def tsa_close_identity! : Nil
    @actions["escape"].call
    raise "Identity is still open" if @mode == Mode::Identity
    trust_look_tick!
    @jobs.drain
  end

  def tsa_people_names : Array(String)
    trust_people.map { |person| "#{person.name}:#{person.level}" }
  end

  def tsa_marks : Array(String)
    trust_people.compact_map { |person| people_row_mark(person).try { |mark| "#{person.name}: #{mark}" } }
  end

  def tsa_row(name : String, width : Int32) : String
    people_row_text(trust_people.find! { |person| person.name == name }, width)
  end

  def tsa_unlisted : Array(String)
    trust_look_unlisted.map(&.row_text)
  end

  def tsa_raise!(fingerprint : String) : Nil
    trust_raise!(fingerprint)
  end

  def tsa_preview_trust : String?
    @merge_preview.try(&.trust_line)
  end

  def tsa_notice : String?
    @browse_notice
  end

  # The footer's line as a footer `room` characters wide draws it.
  def tsa_footer(room : Int32) : String
    line = @link_status.to_s
    return line if line.size <= room
    footer_file_fit(line, room, ->(text : String) { text.size }) || footer_file_short(line) || line
  end

  def tsa_bell_number : Int32?
    bell_changes_number(@bell.not_nil!)
  end

  def tsa_bell_idle? : Bool
    bell_idle?(@bell.not_nil!)
  end

  # The popup opened as a press on the bell's glyph opens it.
  def tsa_open_bell! : BellFace::Tab
    @actions["open-bell"].call
    @bell_tab
  end

  # The Changes tab's rows, top to bottom: the trust row's words in
  # `room` characters, then the notes' titles.
  def tsa_bell_rows(room : Int32 = 1000) : Array(String)
    bell = @bell.not_nil!
    row = bell_trust_rows > 0 ? BellFace.trust_row(trust_since, room, &.size) : nil
    [row].compact + (bell.tracking ? bell.updates.map(&.title) : [] of String)
  end

  # The popup's rows and 'Turn it on' as a press finds them, top to bottom.
  def tsa_bell_targets : Array(BellTarget)
    found = bell_targets.select { |(kind, _, _)| kind.row? || kind.trust_row? || kind.turn_on? }
    found.sort_by! { |(_, rect, _)| rect[1] }.map(&.[0])
  end

  def tsa_bell_offers?(kind : BellTarget) : Bool
    bell_targets.any?(&.[0].==(kind))
  end

  def tsa_bell_press!(kind : BellTarget) : Nil
    _, _, payload = bell_targets.find!(&.[0].==(kind))
    press_bell_target!(kind, payload)
  end

  def tsa_bell_strip : String?
    cleared_at(ClearPlace::BellChanges).try(&.label)
  end

  def tsa_bell_line : String
    bell_line(@bell.not_nil!)
  end

  def tsa_bell_untracked? : Bool
    bell_untracked_changes?(@bell.not_nil!)
  end

  def tsa_identity_open? : Bool
    @mode == Mode::Identity
  end

  # A frame of the import window drew the first `count` trust rows of the
  # copy it shows, whole.
  def tsa_preview_drew!(count : Int32) : Nil
    report = @merge_preview.not_nil!
    merge_trust_drew!(@merge_preview_path, report.identity_trust.first(count))
  end

  # The trust rows a frame would take as drawn, of rows `width` wide.
  def tsa_preview_shown(lines : Int32, width : Int32) : Array(String)
    report = @merge_preview.not_nil!
    rows = MergePreviewFit.rows(report) { |change| merge_preview_block_text(change) }
    shown, _ = MergePreviewFit.shown(rows, lines)
    merge_trust_shown(report, shown, width, &.size).map(&.name)
  end

  def tsa_preview_rows : Array(String)
    @merge_preview.not_nil!.identity_trust.map(&.row_text)
  end

  def tsa_error : String?
    @identity_error
  end
end

private class TsaKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(name : String)
    @key = OpenSSL::PKey::Ed25519.generate
    public_key = @key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def short : String
    Burl::Identity::TrustChanges.short_key(fingerprint)
  end

  def sign(statement : Bytes) : Bytes
    @key.sign(Burl::Identity.signed_data(statement))
  end
end

private def tsa_tool(name : String) : String
  Process.find_executable(name) || raise "#{name} is not on PATH; these specs need OpenSSH's ssh-keygen"
end

# A notebook file with lenovo's key for it (none with `keyed` false),
# linked with studio-mac. Yields the notebook, its notes, lenovo's root
# and studio-mac.
private def tsa_notebook(keyed : Bool = true, &)
  dir = File.tempname("burl-trust-since")
  Dir.mkdir_p(File.join(dir, ".ssh"), 0o700)
  key_path = File.join(dir, ".ssh", "burl_ed25519")
  Process.run(tsa_tool("ssh-keygen"), ["-q", "-t", "ed25519", "-N", "", "-C", "lenovo", "-f", key_path],
    env: {"HOME" => dir} of String => String?)
  public_key, _ = Burl::Identity::Trust.parse_key_line(File.read("#{key_path}.pub"))
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, "lenovo", key_path)
  names = {"HOME", "BURL_UI_SETTINGS", "SSH_AUTH_SOCK", "XDG_STATE_HOME"}
  saved = names.to_a.to_h { |name| {name, ENV[name]?} }
  saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
  ENV["HOME"] = dir
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  ENV["XDG_STATE_HOME"] = File.join(dir, "state")
  ENV.delete("SSH_AUTH_SOCK")
  store = Burl::Identity::Store.new(File.join(dir, "config"), nil)
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  Burl::UI::TrustSinceReads.on = true
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      studio = TsaKey.new("studio-mac")
      store.update! { |config| config.global = root }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, studio.root) }
      Burl::Identity::Link.sign_half!(db.db, store.signer(root), studio.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, studio, root.fingerprint)
      store.update! { |config| config.global = nil } unless keyed
      db.save
      begin
        yield db, notes, root, studio
      ensure
        TSA_WINDOWS.each(&.jobs.drain)
      end
    end
  ensure
    TSA_WINDOWS.clear
    Burl::Attribution.identity, Burl::Attribution.process = saved_identity, saved_process
    Burl::UI::TrustSinceReads.on = false
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    FileUtils.rm_rf(dir)
  end
end

private def tsa_trust(db : Burl::Database, signer : TsaKey, subject : TsaKey, level : String) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, level,
    key: subject.root.public_key, name: subject.root.name)
end

private def tsa_kept_files : Array(String)
  folder = File.join(ENV["XDG_STATE_HOME"], "burl", "trust-seen")
  Dir.exists?(folder) ? Dir.children(folder) : [] of String
end

private def tsa_change(name : String, quoted : Bool, before : String?, after : String?,
                       agent : Bool = false) : Burl::Identity::TrustChanges::Change
  Burl::Identity::TrustChanges::Change.new(name, "wn3N...HHg", quoted, agent, before, after, "galaxy-s24")
end

describe "the footer's line for trust changed since the last look (REVIEW 3080)" do
  it "names one change in the sync line's words, and counts more than one" do
    footer = Burl::UI::Footer
    footer.trust_since([tsa_change("Dana", true, nil, "trusted")]).should eq(
      %(Trust changed since you last looked: "Dana" wn3N...HHg trusted by galaxy-s24. See Identity.))
    footer.trust_since([tsa_change("Dana", true, nil, "trusted")], named: false).should eq(
      "Trust changed since you last looked: wn3N...HHg trusted by galaxy-s24. See Identity.")
    footer.trust_since([tsa_change("Sam", false, "verified", "trusted")]).should eq(
      "Trust changed since you last looked: Sam raised to trusted by galaxy-s24. See Identity.")
    footer.trust_since([tsa_change("Jo", false, "trusted", "verified")]).should eq(
      "Trust changed since you last looked: Jo lowered to verified by galaxy-s24. See Identity.")
    three = [tsa_change("Dana", true, nil, "trusted"), tsa_change("Jo", false, "trusted", "verified"),
             tsa_change("Cy", false, "trusted", nil)]
    footer.trust_since(three).should eq("Trust changed since you last looked: 3 people. See Identity.")
    footer.trust_since(three, named: false).should eq(footer.trust_since(three))
    with_agent = [three[0], tsa_change("lane-a", false, nil, "guidance", agent: true)]
    footer.trust_since(with_agent).should eq("Trust changed since you last looked: 2 changes. See Identity.")
  end

  it "shortens a long name and then the computer's name for a narrow footer, and keeps the key part and the level" do
    footer = Burl::UI::Footer
    lead = "Trust changed since you last looked: "
    long = Burl::Identity::TrustChanges::Change.new("D" * 300, "wn3N...HHg", true, false, nil, "trusted", "g" * 300)
    footer.trust_since_fitted([long], 2000, &.size).should eq(footer.trust_since([long]))
    footer.trust_since_fitted([long], 90, &.size).should eq(%(#{lead}"D.." wn3N...HHg trusted by gggggggg... See Identity.))
    known = Burl::Identity::TrustChanges::Change.new("S" * 300, "Qb7x...2Lk", false, false, "verified", "trusted", "galaxy-s24")
    footer.trust_since_fitted([known], 90, &.size).should eq("#{lead}SSSS.. raised to trusted by galaxy-s24. See Identity.")
    two = [long, known]
    footer.trust_since_fitted(two, 90, &.size).should eq(footer.trust_since(two))
  end

  it "fits the line it said to the footer's width" do
    tsa_notebook do |db, notes, _root, studio|
      long = TsaKey.new("D" * 40)
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, long, "trusted")
      app.tsa_refresh!
      lead = "Trust changed since you last looked: "
      app.tsa_footer(2000).should eq(%(#{lead}"#{"D" * 40}" #{long.short} trusted by studio-mac. See Identity.))
      app.tsa_footer(100).should eq(%(#{lead}"#{"D" * 11}.." #{long.short} trusted by studio-mac. See Identity.))
      # Another message has no fitting of its own.
      app.tsa_quiet!
      app.tsa_footer(10).should eq("")
    end
  end

  it "says nothing the first time the notebook is opened, and keeps what stands" do
    tsa_notebook do |db, notes, _root, studio|
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_since.should be_empty
      app.tsa_status.should_not contain("Trust changed")
      tsa_kept_files.size.should eq(1)
    end
  end

  it "says a change that lands while the window is open, once, and again when the notebook is opened again" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      line = %(Trust changed since you last looked: "Dana" #{dana.short} trusted by studio-mac. See Identity.)
      app.tsa_status.should eq(line)
      app.tsa_since.should eq([%("Dana" #{dana.short}: trusted by studio-mac)])

      # Nothing landed since: the line is not said again in this opening.
      app.tsa_quiet!
      app.tsa_refresh!
      app.tsa_status.should eq("")
      app.tsa_since.size.should eq(1)

      again = Burl::UI::App.new(notes, db)
      again.tsa_refresh!
      again.tsa_status.should eq(line)
    end
  end

  it "counts a person removed since the look" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      tsa_trust(db, studio, dana, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "none")
      app.tsa_refresh!
      app.tsa_status.should eq("Trust changed since you last looked: Dana removed by studio-mac. See Identity.")
    end
  end

  it "reads nothing and keeps nothing with no key for the notebook" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_since.should be_empty
      app.tsa_status.should_not contain("Trust changed")
      tsa_kept_files.should be_empty
    end
  end

  it "has one read out at a time, and asks again when rows landed while it was out" do
    tsa_notebook do |db, notes, _root, studio|
      dana, erin = TsaKey.new("Dana"), TsaKey.new("Erin")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      next if db.in_memory?
      app.tsa_hold!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh_only!
      app.tsa_busy?.should be_true
      tsa_trust(db, studio, erin, "trusted")
      app.tsa_refresh_only!
      app.tsa_since.should be_empty
      app.tsa_release!
      app.tsa_since.size.should eq(2)
      app.tsa_status.should eq("Trust changed since you last looked: 2 people. See Identity.")
    end
  end

  it "drops a read that lands for a notebook that is no longer the open one, and keeps the list when a read failed" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      app.tsa_since.size.should eq(1)
      app.tsa_land!(db, nil)
      app.tsa_since.size.should eq(1)
      with_test_db do |other|
        app.tsa_land!(other, [] of Burl::Identity::TrustChanges::Change)
        app.tsa_since.size.should eq(1)
      end
    end
  end
end

# An agent's key in `db` under `name`, certified by `certifier`. Answers
# its fingerprint.
private def tsa_agent(db : Burl::Database, name : String, certifier : TsaKey) : String
  public_key = OpenSSL::PKey::Ed25519.generate.raw_public_key
  fingerprint = Burl::Identity.fingerprint(public_key)
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      fingerprint, public_key, name)
    signature = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, public_key, name))
    conn.exec(<<-SQL, fingerprint, certifier.fingerprint, name, signature)
      INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
      VALUES (?, ?, ?, ?)
      SQL
  end
  fingerprint
end

private def tsa_kept_text : String
  folder = File.join(ENV["XDG_STATE_HOME"], "burl", "trust-seen")
  File.read(File.join(folder, Dir.children(folder).first))
end

describe Burl::UI::TrustSinceReads do
  it "is on in burl as built, and off for this suite outside the specs of it" do
    Burl::UI::TrustSinceReads::IN_BURL.should be_true
    Burl::UI::TrustSinceReads.on?.should be_false
  end
end

# An agent's key in `db` under `name`, certified by this computer's own key.
private def tsa_own_agent(db : Burl::Database, name : String, root : Burl::Identity::Root) : String
  public_key = OpenSSL::PKey::Ed25519.generate.raw_public_key
  fingerprint = Burl::Identity.fingerprint(public_key)
  signer = Burl::Attribution.identity.not_nil!.signer(root)
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      fingerprint, public_key, name)
    signature = signer.sign(Burl::Identity::Alias.statement(root.fingerprint, public_key, name))
    conn.exec(<<-SQL, fingerprint, root.fingerprint, name, signature)
      INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
      VALUES (?, ?, ?, ?)
      SQL
  end
  fingerprint
end

private TSA_ROW  = Burl::UI::App::LINK_ROW_H
private TSA_LINE = Burl::UI::App::IDENTITY_LINE_H
# A changed person's row: its mark has a line of its own.
private TSA_MARKED = TSA_ROW + Burl::UI::App::TRUST_LOOK_MARK_H

describe "Identity and the trust levels changed since it was last opened (REVIEW 3080)" do
  it "marks a new person and a changed one, lists who has no row, and shows none of it the next time" do
    tsa_notebook do |db, notes, _root, studio|
      dana, jo, cy = TsaKey.new("Dana"), TsaKey.new("Jo"), TsaKey.new("Cy")
      tsa_trust(db, studio, jo, "trusted")
      tsa_trust(db, studio, cy, "trusted")
      bot = tsa_agent(db, "lane-a", studio)
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!

      tsa_trust(db, studio, dana, "trusted")
      tsa_trust(db, studio, jo, "verified")
      tsa_trust(db, studio, cy, "none")
      Burl::Identity::Trust.record!(db.db, studio, bot, "guidance")
      app.tsa_refresh!
      app.tsa_since.size.should eq(4)

      app.tsa_open_identity!
      app.tsa_marks.should eq(["Dana: changed: new.", "Jo: changed: was trusted."])
      app.tsa_row("Jo", 2000).should eq("by studio-mac: #{app.people_row_line("verified")}")
      app.tsa_unlisted.should eq(["Cy #{cy.short}: removed by studio-mac", "lane-a (agent): its guidance counts, by studio-mac"])
      # Opening it keeps nothing; the frame that draws it does.
      app.tsa_since.size.should eq(4)
      app.tsa_frame!.should eq(["Dana: changed: new.", "Jo: changed: was trusted.",
                                "Cy #{cy.short}: removed by studio-mac", "lane-a (agent): its guidance counts, by studio-mac"])
      app.tsa_since.should be_empty
      # The marks stay for this opening.
      app.tsa_marks.size.should eq(2)
      app.tsa_quiet!
      app.tsa_close_identity!
      app.tsa_refresh!
      app.tsa_status.should eq("")

      app.tsa_open_identity!
      app.tsa_marks.should be_empty
      app.tsa_unlisted.should be_empty
      again = Burl::UI::App.new(notes, db)
      again.tsa_refresh!
      again.tsa_status.should eq("")
    end
  end

  it "has the mark on a line of its own, so the row's line is as for anybody" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_open_identity!
      app.tsa_marks.should eq(["Dana: changed: new."])
      app.tsa_row("Dana", 2000).should eq("by studio-mac: #{app.people_row_line("trusted")}")
    end
  end

  it "puts changed people first, counts what a small box leaves out, and says and marks the rest afterwards" do
    tsa_notebook do |db, notes, _root, studio|
      abe, bea, dana, zed, cy = TsaKey.new("Abe"), TsaKey.new("Bea"), TsaKey.new("Dana"), TsaKey.new("Zed"), TsaKey.new("Cy")
      tsa_trust(db, studio, abe, "trusted")
      tsa_trust(db, studio, bea, "trusted")
      tsa_trust(db, studio, cy, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      tsa_trust(db, studio, zed, "trusted")
      tsa_trust(db, studio, cy, "none")
      app.tsa_refresh!
      app.tsa_since.size.should eq(3)

      app.tsa_open_identity!
      # Room for one changed row, the heading with one line, and the count.
      app.tsa_frame!(TSA_MARKED + 3 * TSA_LINE).should eq(["Dana: changed: new.", "Cy #{cy.short}: removed by studio-mac", "... and 1 more"])
      app.tsa_since.should eq([%("Zed" #{zed.short}: trusted by studio-mac)])
      # The same frame again writes nothing new.
      kept = tsa_kept_text
      app.tsa_frame!(TSA_MARKED + 3 * TSA_LINE).size.should eq(3)
      tsa_kept_text.should eq(kept)

      app.tsa_quiet!
      app.tsa_close_identity!
      app.tsa_status.should eq(%(Trust changed since you last looked: "Zed" #{zed.short} trusted by studio-mac. See Identity.))

      app.tsa_open_identity!
      app.tsa_marks.should eq(["Zed: changed: new."])
      app.tsa_frame!(TSA_MARKED).should eq(["Zed: changed: new."])
      app.tsa_since.should be_empty
    end
  end

  it "keeps nothing in a box too small for a row, and counts what is left" do
    tsa_notebook do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      kept = tsa_kept_text
      app.tsa_open_identity!
      app.tsa_frame!(TSA_MARKED - 1).should eq(["... and 1 more"])
      tsa_kept_text.should eq(kept)
      app.tsa_since.size.should eq(1)
    end
  end

  it "holds room for a change under the rows drawn above Other people, and none when nothing changed" do
    tsa_notebook do |db, notes, _root, studio|
      dana, cy = TsaKey.new("Dana"), TsaKey.new("Cy")
      tsa_trust(db, studio, cy, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_open_identity!
      app.tsa_held.should eq(0)
      app.tsa_close_identity!

      # The only person, removed: the section's heading, "No one added yet.", the list's heading and a line.
      tsa_trust(db, studio, cy, "none")
      app.tsa_open_identity!
      app.tsa_held.should eq(Burl::UI::App::TRUST_LOOK_HEAD + TSA_LINE + 8 + 2 * TSA_LINE)
      app.tsa_frame!(2 * TSA_LINE).should eq(["Cy #{cy.short}: removed by studio-mac"])
      app.tsa_close_identity!

      # A changed row, and with a second change the line that counts.
      tsa_trust(db, studio, dana, "trusted")
      tsa_trust(db, studio, cy, "verified")
      app.tsa_open_identity!
      app.tsa_held.should eq(Burl::UI::App::TRUST_LOOK_HEAD + TSA_MARKED + TSA_LINE)
    end
  end

  it "leaves room for the only person, removed, under as many linked machines as the box holds" do
    tsa_notebook do |db, notes, root, studio|
      cy = TsaKey.new("Cy")
      tsa_trust(db, studio, cy, "trusted")
      signer = Burl::Attribution.identity.not_nil!.signer(root)
      6.times do |n|
        machine = TsaKey.new("mac-#{n}")
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, machine.root) }
        Burl::Identity::Link.sign_half!(db.db, signer, machine.fingerprint)
        Burl::Identity::Link.sign_half!(db.db, machine, root.fingerprint)
      end
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, cy, "none")
      app.tsa_open_identity!
      app.tsa_people_names.should be_empty
      button = Burl::UI::App::LINK_BUTTON_H
      # This machine's row, no agent, the machines' heading; then what is held:
      # Other people's heading, "No one added yet.", the list's heading and a line.
      above = 26 + 46 + TSA_LINE + 8 + 38
      held = Burl::UI::App::TRUST_LOOK_HEAD + TSA_LINE + 8 + 2 * TSA_LINE
      app.tsa_held.should eq(held)
      line = ["Cy #{cy.short}: removed by studio-mac"]
      (above + held + button..above + held + button + 8 * TSA_ROW).each do |room|
        machines, lines, more = app.tsa_box(room)
        machines.should eq({(room - above - held - button) // TSA_ROW, 7}.min)
        lines.should eq(line)
        more.should eq(0)
      end
      # One pixel less than that and the line has no room: nothing is kept.
      app.tsa_box(above + held + button - 1).should eq({0, [] of String, 1})
    end
  end

  it "says at closing a change that landed while Identity was open with nothing changed" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_open_identity!
      app.tsa_marks.should be_empty
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      app.tsa_status.should_not contain("Trust changed")
      app.tsa_close_identity!
      app.tsa_status.should eq(%(Trust changed since you last looked: "Dana" #{dana.short} trusted by studio-mac. See Identity.))
    end
  end

  it "lists what changed when this machine's own key is ended, and keeps what it drew" do
    tsa_notebook do |db, notes, root, studio|
      dana, erin, finn = TsaKey.new("Dana"), TsaKey.new("Erin"), TsaKey.new("Finn")
      tsa_trust(db, studio, dana, "trusted")
      tsa_trust(db, studio, erin, "trusted")
      tsa_trust(db, studio, finn, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      Burl::Identity::Link.revoke_key!(db.db, studio, root.fingerprint)
      app.tsa_refresh!
      app.tsa_since.size.should eq(3)
      app.tsa_open_identity!
      app.tsa_held(ended: true).should eq(26 + 3 * TSA_LINE)
      # The heading, one line and the count.
      said = app.tsa_frame_ended!(3 * TSA_LINE)
      said.size.should eq(2)
      said[0].should start_with("Dana #{dana.short}: removed")
      said[1].should eq("... and 2 more")
      app.tsa_since.size.should eq(2)
      app.tsa_close_identity!
      app.tsa_open_identity!
      app.tsa_frame_ended!.size.should eq(2)
      app.tsa_since.should be_empty
    end
  end

  it "does not keep a line too narrow for what changed, and keeps it once it can be read" do
    tsa_notebook do |db, notes, _root, studio|
      long = TsaKey.new("C" * 40)
      tsa_trust(db, studio, long, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, long, "none")
      app.tsa_refresh!
      app.tsa_open_identity!
      # Too narrow for the key part and the change: drawn cut, and not seen.
      app.tsa_frame!(width: 12).size.should eq(1)
      app.tsa_since.size.should eq(1)
      # Wide enough for a cut name, the key part and the change.
      said = app.tsa_frame!(width: 60)
      said.should eq(["#{"C" * 24}.. #{long.short}: removed by studio-mac"])
      app.tsa_since.should be_empty
    end
  end

  it "reads the people fresh when a key that decided a level is ended" do
    tsa_notebook do |db, notes, root, studio|
      dana = TsaKey.new("Dana")
      tsa_trust(db, studio, dana, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_open_identity!
      app.tsa_people_names.should eq(["Dana:trusted"])
      app.tsa_close_identity!

      Burl::Identity::Link.revoke_key!(db.db, Burl::Attribution.identity.not_nil!.signer(root), studio.fingerprint)
      app.tsa_open_identity!
      app.tsa_people_names.should be_empty
      app.tsa_marks.should be_empty
      app.tsa_frame!.should eq(["Dana #{dana.short}: removed, studio-mac's key ended"])
      app.tsa_since.should be_empty
    end
  end

  it "lists this computer's own agent when a linked computer ticks it" do
    tsa_notebook do |db, notes, root, studio|
      bot = tsa_own_agent(db, "lane-b", root)
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      Burl::Identity::Trust.record!(db.db, studio, bot, "guidance")
      app.tsa_refresh!
      app.tsa_since.should eq(["lane-b (agent): its guidance counts, by studio-mac"])
      app.tsa_open_identity!
      app.tsa_frame!.should eq(["lane-b (agent): its guidance counts, by studio-mac"])
      app.tsa_since.should be_empty
    end
  end

  it "still says a change that lands between Identity's read and the frame that draws it" do
    tsa_notebook do |db, notes, _root, studio|
      dana, erin = TsaKey.new("Dana"), TsaKey.new("Erin")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_open_identity!
      tsa_trust(db, studio, erin, "trusted")
      tsa_trust(db, studio, dana, "verified")
      app.tsa_frame!.should eq(["Dana: changed: new."])
      app.tsa_quiet!
      app.tsa_close_identity!
      # Dana is kept as the look read her, so her second change is said too.
      app.tsa_status.should eq("Trust changed since you last looked: 2 people. See Identity.")
    end
  end

  it "keeps nothing and marks nothing when the rows move under Identity's read" do
    tsa_notebook do |db, notes, root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      kept = tsa_kept_text
      read = app.tsa_look_read(root.fingerprint) { tsa_trust(db, studio, TsaKey.new("Dana"), "trusted") }
      read.should be_nil
      tsa_kept_text.should eq(kept)
    end
  end

  it "goes on saying the change when what was drawn cannot be written" do
    tsa_notebook do |db, notes, _root, studio|
      pending!("permissions do not hold this user back") if LibC.getuid == 0
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      folder = File.join(ENV["XDG_STATE_HOME"], "burl", "trust-seen")
      kept = tsa_kept_text
      File.chmod(folder, 0o500)
      begin
        app.tsa_open_identity!
        app.tsa_frame!.should eq(["Dana: changed: new."])
      ensure
        File.chmod(folder, 0o700)
      end
      tsa_kept_text.should eq(kept)
      tsa_kept_files.size.should eq(1)
      app.tsa_marks.should eq(["Dana: changed: new."])
      app.tsa_since.size.should eq(1)
      again = Burl::UI::App.new(notes, db)
      again.tsa_refresh!
      again.tsa_status.should contain("Trust changed since you last looked")
    end
  end

  it "keeps a level changed in Identity for that person only, and no later frame writes over it" do
    tsa_notebook do |db, notes, root, studio|
      dana, erin = TsaKey.new("Dana"), TsaKey.new("Erin")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "verified")
      tsa_trust(db, studio, erin, "trusted")
      app.tsa_open_identity!
      app.tsa_marks.should eq(["Dana: changed: new.", "Erin: changed: new."])

      # Raised before any frame drew her row: her mark goes, Erin's stays.
      app.tsa_raise!(dana.fingerprint)
      app.tsa_error.should be_nil
      Burl::Identity::Trust.level_of(db.db, dana.fingerprint, root.fingerprint).should eq("trusted")
      app.tsa_marks.should eq(["Erin: changed: new."])
      app.tsa_frame!(0).should eq(["... and 1 more"])
      app.tsa_close_identity!
      app.tsa_since.should eq([%("Erin" #{erin.short}: trusted by studio-mac)])
    end
  end

  it "shows no mark and keeps nothing with no key for the notebook" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_open_identity!
      app.tsa_marks.should be_empty
      app.tsa_frame!.should be_empty
      tsa_kept_files.should be_empty
    end
  end
end

describe "reading whose trust changed when the kept file cannot be read (REVIEW 3080)" do
  it "leaves the file as it was, tries again at the next refresh, and says the change once it reads" do
    tsa_notebook do |db, notes, _root, studio|
      pending!("permissions do not hold this user back") if LibC.getuid == 0
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      kept = tsa_kept_text
      folder = File.join(ENV["XDG_STATE_HOME"], "burl", "trust-seen")
      file = File.join(folder, Dir.children(folder).first)
      tsa_trust(db, studio, dana, "trusted")
      File.chmod(file, 0o000)
      begin
        app.tsa_refresh!
        app.tsa_status.should_not contain("Trust changed")
        app.tsa_busy?.should be_false
        # Nothing moved, and the next refresh asks again all the same.
        app.tsa_hold!
        app.tsa_refresh_only!
        app.tsa_busy?.should be_true
        app.tsa_release!
      ensure
        File.chmod(file, 0o600)
      end
      tsa_kept_text.should eq(kept)
      app.tsa_refresh!
      app.tsa_status.should eq(%(Trust changed since you last looked: "Dana" #{dana.short} trusted by studio-mac. See Identity.))
    end
  end
end

# A fork of Welcome at a scratch path, in which studio-mac trusts Dana.
# With `edit`, a line of the fork is set too.
private def tsa_fork(db : Burl::Database, notes : Burl::Notes, studio : TsaKey, edit : Bool, &)
  path = File.tempname("burl-trust-since-fork", ".burl")
  begin
    welcome = notes.all.find! { |n| n.title == "Welcome" }
    Burl::Fork.write!(db, welcome.id, path)
    fork = Burl::Database.open(path)
    begin
      if edit
        blocks = Burl::Blocks.new(fork.db)
        note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Welcome" }
        blocks.set_text(blocks.of(note.id)[0].stable_id, "edited in the fork")
      end
      tsa_trust(fork, studio, TsaKey.new("Dana"), "trusted")
      fork.save
    ensure
      fork.close
    end
    yield path
  ensure
    {path, "#{path}-wal", "#{path}-shm"}.each { |file| File.delete?(file) }
  end
end

describe "the sync line's trust half in a narrow footer (REVIEW 3080)" do
  it "shortens the name and keeps the notes counted in front, the level and the computer" do
    footer = Burl::UI::Footer
    whole = Burl::Serve::SyncRecord::Ended::Whole
    lead = "Synced with galaxy-s24 at 14:32: 3 changes came in, 2 sent. Trust: "
    known = Burl::Identity::TrustChanges::Change.new("S" * 300, "Qb7x...2Lk", false, false, "verified", "trusted", "galaxy-s24")
    full, _, refusal = footer.sync_ended(whole, "galaxy-s24", "14:32", 3, 2, 0, [known])
    refusal.should be_false
    footer.sync_ended_fitted(whole, "galaxy-s24", "14:32", 3, 2, 0, [known], 2000, &.size).should eq(full)
    footer.sync_ended_fitted(whole, "galaxy-s24", "14:32", 3, 2, 0, [known], 120, &.size).should eq(
      "#{lead}#{"S" * 18}.. raised to trusted by galaxy-s24.")
    seen = Burl::Identity::TrustChanges::Change.new("D" * 300, "wn3N...HHg", true, false, nil, "trusted", "g" * 300)
    footer.sync_ended_fitted(whole, "galaxy-s24", "14:32", 3, 2, 0, [seen], 110, &.size).should eq(
      %(#{lead}"D.." wn3N...HHg trusted by #{"g" * 12}...))
    two = [known, seen]
    counted, _, _ = footer.sync_ended(whole, "galaxy-s24", "14:32", 3, 2, 0, two)
    footer.sync_ended_fitted(whole, "galaxy-s24", "14:32", 3, 2, 0, two, 60, &.size).should eq(counted)
    none = [] of Burl::Identity::TrustChanges::Change
    plain, _, _ = footer.sync_ended(whole, "galaxy-s24", "14:32", 3, 2, 0, none)
    footer.sync_ended_fitted(whole, "galaxy-s24", "14:32", 3, 2, 0, none, 20, &.size).should eq(plain)
  end
end

describe "the import window with no key for the notebook (REVIEW 3080)" do
  it "says trust was not asked on the preview's trust line" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      tsa_fork(db, notes, studio, edit: true) do |path|
        app.preview_copy!(path)
        app.tsa_preview_trust.should eq("Trust: not asked. This computer has no key for this notebook.")
      end
    end
  end

  it "says it in the notice for a copy whose notes have not changed" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      tsa_fork(db, notes, studio, edit: false) do |path|
        app.preview_copy!(path)
        app.tsa_preview_trust.should be_nil
        app.tsa_notice.to_s.should end_with(" Trust: not asked. This computer has no key for this notebook.")
      end
    end
  end

  it "names the change with a key" do
    tsa_notebook do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      tsa_fork(db, notes, studio, edit: true) do |path|
        app.preview_copy!(path)
        app.tsa_preview_trust.should eq("1 trust change(s)")
      end
    end
  end
end

# `count` notes changed since they were looked at, with tracking on.
private def tsa_changed_notes(db : Burl::Database, notes : Burl::Notes, count : Int32) : Nil
  made = (1..count).map { |n| notes.create(nil, "Note #{n}", body: "text") }
  Burl::Seen.new(db.db, notes).enable!
  sleep 3.milliseconds
  made.each do |note|
    line = notes.blocks.of(note.id).first.stable_id
    notes.set_body_lines(note.id, [{line.as(String?), note.body}, {nil.as(String?), "more"}])
  end
  db.save
end

private alias TsaBell = Burl::UI::App::BellTarget

describe "the bell's row for trust changed since the last look (REVIEW 3080)" do
  it "names one change in the footer's words and counts more, as changes when an agent is among them" do
    face = Burl::UI::BellFace
    none = [] of Burl::Identity::TrustChanges::Change
    face.trust_row(none, 1000, &.size).should be_nil
    face.trust_row([tsa_change("Dana", true, nil, "trusted")], 1000, &.size).should eq(%(Trust: "Dana" wn3N...HHg trusted by galaxy-s24))
    face.trust_row([tsa_change("Sam", false, "verified", "trusted")], 1000, &.size).should eq("Trust: Sam raised to trusted by galaxy-s24")
    face.trust_row([tsa_change("Cy", false, "trusted", nil)], 1000, &.size).should eq("Trust: Cy removed by galaxy-s24")
    three = [tsa_change("Dana", true, nil, "trusted"), tsa_change("Jo", false, "trusted", "verified"),
             tsa_change("Cy", false, "trusted", nil)]
    face.trust_row(three, 1000, &.size).should eq("Trust: 3 people changed since you last looked")
    with_agent = [three[0], tsa_change("lane-a", false, nil, "guidance", agent: true)]
    face.trust_row(with_agent, 1000, &.size).should eq("Trust: 2 changes since you last looked")
  end

  it "keeps the key part and the level of somebody first seen with a very long name on a computer with a long name" do
    long = Burl::Identity::TrustChanges::Change.new("D" * 300, "wn3N...HHg", true, false, nil, "trusted", "g" * 300)
    row = Burl::UI::BellFace.trust_row([long], 60, &.size).not_nil!
    row.should eq(%(Trust: "D.." wn3N...HHg trusted by #{"g" * 23}..))
    row.size.should eq(60)
    row.should_not contain("\n")
  end

  it "comes when a person is added while the window is open, first on Changes and counted by the bell" do
    tsa_notebook do |db, notes, _root, studio|
      tsa_changed_notes(db, notes, 2)
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_bell_number.should eq(2)
      app.tsa_open_bell!.changes?.should be_true
      app.tsa_bell_targets.first(2).should eq([TsaBell::Row, TsaBell::Row])
      app.close_bell!

      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      app.tsa_bell_number.should eq(3)
      app.tsa_bell_idle?.should be_false
      app.tsa_open_bell!.changes?.should be_true
      app.tsa_bell_rows.size.should eq(3)
      app.tsa_bell_rows.first.should eq(%(Trust: "Dana" #{dana.short} trusted by studio-mac))
      app.tsa_bell_targets.first(3).should eq([TsaBell::TrustRow, TsaBell::Row, TsaBell::Row])
      app.tsa_bell_line.should eq("2 notes changed since you looked")
    end
  end

  it "is first above five notes, and no note pushes it out" do
    tsa_notebook do |db, notes, _root, studio|
      tsa_changed_notes(db, notes, 7)
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_bell_number.should eq(8)
      app.tsa_open_bell!
      rows = app.tsa_bell_rows
      rows.size.should eq(6)
      rows.first.should start_with("Trust: ")
      app.tsa_bell_targets.first(6).should eq([TsaBell::TrustRow] + [TsaBell::Row] * 5)
    end
  end

  it "is there with tracking off: the bell counts it, opens on Changes, and the row is above Turn it on" do
    tsa_notebook do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_bell_number.should be_nil
      app.tsa_bell_idle?.should be_true
      app.tsa_open_bell!.questions?.should be_true
      app.close_bell!

      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_bell_number.should eq(1)
      app.tsa_bell_idle?.should be_false
      app.tsa_open_bell!.changes?.should be_true
      app.tsa_bell_untracked?.should be_true
      app.tsa_bell_rows.size.should eq(1)
      app.tsa_bell_line.should eq("Changes are not tracked in this notebook.")
      # Turn it on is on that line, above the row.
      app.tsa_bell_targets.first(2).should eq([TsaBell::TurnOn, TsaBell::TrustRow])
      app.tsa_bell_offers?(TsaBell::ClearAll).should be_false
    end
  end

  it "is neither cleared nor counted by Clear all" do
    tsa_notebook do |db, notes, _root, studio|
      tsa_changed_notes(db, notes, 2)
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_open_bell!
      app.tsa_bell_press!(TsaBell::ClearAll)
      app.tsa_bell_strip.should eq("Cleared 2 notes")
      app.tsa_bell_number.should eq(1)
      app.tsa_bell_rows.size.should eq(1)
      app.tsa_bell_rows.first.should start_with("Trust: ")
      app.tsa_bell_offers?(TsaBell::ClearAll).should be_false
      app.tsa_since.size.should eq(1)
      app.tsa_bell_line.should eq("No notes changed since you looked")
      app.tsa_bell_press!(TsaBell::Undo)
      app.tsa_bell_number.should eq(3)
    end
  end

  it "counts a removed person, opens Identity at a press, and goes when Identity has drawn the change" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      tsa_trust(db, studio, dana, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_bell_number.should be_nil
      tsa_trust(db, studio, dana, "none")
      app.tsa_refresh!
      app.tsa_bell_number.should eq(1)
      app.tsa_open_bell!
      app.tsa_bell_rows.should eq(["Trust: Dana removed by studio-mac"])
      app.tsa_bell_press!(TsaBell::TrustRow)
      app.tsa_identity_open?.should be_true
      # Opened and not yet drawn: the bell still counts it.
      app.tsa_bell_number.should eq(1)
      app.tsa_frame!.should eq(["Dana #{dana.short}: removed by studio-mac"])
      app.tsa_bell_number.should be_nil
      app.tsa_close_identity!
      app.tsa_refresh!
      app.tsa_bell_number.should be_nil
      app.tsa_bell_idle?.should be_true
    end
  end

  it "has no row with no key for the notebook" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_bell_number.should be_nil
      app.tsa_open_bell!.questions?.should be_true
      tsa_kept_files.should be_empty
    end
  end
end

# A fork of Welcome at a scratch path, with a line of it edited, that the
# block changes. Yields its path.
private def tsa_fork_of(db : Burl::Database, notes : Burl::Notes, change : Burl::Database ->, &)
  path = File.tempname("burl-trust-since-fork", ".burl")
  begin
    welcome = notes.all.find! { |n| n.title == "Welcome" }
    Burl::Fork.write!(db, welcome.id, path)
    fork = Burl::Database.open(path)
    begin
      blocks = Burl::Blocks.new(fork.db)
      note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Welcome" }
      blocks.set_text(blocks.of(note.id)[0].stable_id, "edited in the fork")
      change.call(fork)
      fork.save
    ensure
      fork.close
    end
    yield path
  ensure
    {path, "#{path}-wal", "#{path}-shm"}.each { |file| File.delete?(file) }
  end
end

describe "a trust change applied in the import window (REVIEW 3080)" do
  it "is not said again when its row was drawn" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_fork_of(db, notes, ->(fork : Burl::Database) { tsa_trust(fork, studio, dana, "trusted"); nil }) do |path|
        app.preview_copy!(path)
        app.tsa_preview_rows.should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
        app.tsa_preview_drew!(1)
        app.apply_merge_preview!
      end
      app.tsa_quiet!
      app.tsa_refresh!
      app.tsa_since.should be_empty
      app.tsa_status.should_not contain("Trust changed")
      app.tsa_bell_number.should be_nil
      again = Burl::UI::App.new(notes, db)
      again.tsa_refresh!
      again.tsa_since.should be_empty
    end
  end

  it "is said afterwards when its row was not on the screen" do
    tsa_notebook do |db, notes, _root, studio|
      dana, erin = TsaKey.new("Dana"), TsaKey.new("Erin")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      change = ->(fork : Burl::Database) { tsa_trust(fork, studio, dana, "trusted"); tsa_trust(fork, studio, erin, "trusted"); nil }
      tsa_fork_of(db, notes, change) do |path|
        app.preview_copy!(path)
        # Two lines: one trust row and "... and N more". A row cut at its end is not drawn either.
        app.tsa_preview_shown(2, 100_000).should eq(["Dana"])
        app.tsa_preview_shown(8, 100_000).should eq(["Dana", "Erin"])
        app.tsa_preview_shown(8, 30).should be_empty
        app.tsa_preview_drew!(1)
        app.apply_merge_preview!
      end
      app.tsa_refresh!
      app.tsa_since.should eq([%("Erin" #{erin.short}: trusted by studio-mac)])
    end
  end

  it "keeps nothing when the level last seen is not the row's before" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      # Dana is verified here, and that is not yet seen in Identity.
      tsa_trust(db, studio, dana, "verified")
      app.tsa_refresh!
      app.tsa_since.should eq([%("Dana" #{dana.short}: verified by studio-mac)])
      kept = tsa_kept_text
      tsa_fork_of(db, notes, ->(fork : Burl::Database) { tsa_trust(fork, studio, dana, "trusted"); nil }) do |path|
        app.preview_copy!(path)
        app.tsa_preview_rows.should eq(["Dana #{dana.short}: raised to trusted by studio-mac"])
        app.tsa_preview_drew!(1)
        app.apply_merge_preview!
      end
      tsa_kept_text.should eq(kept)
      app.tsa_refresh!
      app.tsa_since.should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
      app.tsa_bell_number.should eq(1)
    end
  end

  it "keeps nothing when the import did not land" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      kept = tsa_kept_text
      tsa_fork_of(db, notes, ->(fork : Burl::Database) { tsa_trust(fork, studio, dana, "trusted"); nil }) do |path|
        app.preview_copy!(path)
        app.tsa_preview_drew!(1)
        File.delete(path)
        expect_raises(Exception) { app.apply_merge_preview! }
      end
      tsa_kept_text.should eq(kept)
      Burl::Identity::Trust.level_of(db.db, dana.fingerprint, Burl::Import.home_key(db.path).not_nil!).should be_nil
    end
  end

  it "keeps nothing for a change that landed on another road" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_fork_of(db, notes, ->(fork : Burl::Database) { tsa_trust(fork, studio, dana, "trusted"); nil }) do |path|
        db.import_from!(path)
      end
      app.tsa_refresh!
      app.tsa_since.should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
    end
  end
end
