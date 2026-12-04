require "./spec_helper"
require "../src/burl/serve"

# Plan 1507, SLICE DROID-PULL: a phone asks home for a fork of one note
# and its subtree (POST /fork?note=<stable id>), answers in it, sends it
# back through /receive, and asks for the next fork with retire=<copy id>
# naming the one it just sent. Opt-in, gated, and only a fork this route
# made is ever retired.

private def with_forking_host(forks : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil,
        receive_enabled: true, forks_enabled: forks)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        host.close
      end
    end
  end
end

private def fork_request(host, gate, note : Burl::Note, retire : String? = nil, code : String? = nil) : HTTP::Client::Response
  query = URI::Params.build do |p|
    p.add "note", note.stable_id
    retire.try { |r| p.add "retire", r }
  end
  HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?#{query}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code || gate.code})
end

# The phone's side: write the fork it was handed, tick the answer, send it.
private def answer_and_send(host, gate, body : String, path : String, round : Int32) : Nil
  File.write(path, body)
  copy = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(copy.db)
    q = notes.all.find { |n| n.title == "Question" }.not_nil!
    notes.set_body(q.id, round.even? ? q.body.sub("- [ ] Yes", "- [x] Yes") : q.body.sub("- [x] Yes", "- [ ] Yes"))
    copy.save
  ensure
    copy.close
  end
  sent = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: File.read(path))
  sent.status_code.should eq(200)
end

private def served_pins(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork:%' AND reason = :r",
    Burl::Fork::SERVED_REASON).as(Int64)
end

describe "Serve's fork-on-request route (plan 1507, DROID-PULL)" do
  it "is refused unless forks are switched on" do
    with_forking_host(forks: false) do |_home, host, gate, active|
      response = fork_request(host, gate, active)
      response.status_code.should eq(403)
      response.body.should contain("forking is disabled")
    end
  end

  it "is refused without a current code, and writes no fork" do
    with_forking_host do |home, host, gate, active|
      fork_request(host, gate, active, code: "000000").status_code.should eq(401)
      home.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(0)
    end
  end

  it "says which note it could not find" do
    with_forking_host do |_home, host, gate, _active|
      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?note=#{"0" * 32}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      response.status_code.should eq(404)
    end
  end

  it "hands over the note and its subtree, and nothing outside it" do
    with_forking_host do |home, host, gate, active|
      response = fork_request(host, gate, active)
      response.status_code.should eq(200)
      copy_id = response.headers[Burl::Serve::Host::COPY_HEADER]
      response.headers[Burl::Serve::Host::DIGEST_HEADER].should eq(Digest::SHA256.hexdigest(response.body))
      with_scratch_path do |path|
        File.write(path, response.body)
        fork = Burl::Database.open(path)
        begin
          titles = Burl::Notes.new(fork.db).all.map(&.title)
          titles.should contain("Active")
          titles.should contain("Question")
          titles.should_not contain("Outside")
        ensure
          fork.close
        end
      end
      home.db.query_one("SELECT reason FROM merkle_roots WHERE name = :n", "fork:#{copy_id}", as: String?)
        .should eq(Burl::Fork::SERVED_REASON)
    end
  end

  it "after N syncs leaves home holding only the phone's current fork" do
    with_forking_host do |home, host, gate, active|
      with_scratch_path(".phone") do |dir|
        Dir.mkdir_p(dir)
        current : String? = nil
        8.times do |round|
          response = fork_request(host, gate, active, retire: current)
          response.status_code.should eq(200)
          if previous = current
            response.headers[Burl::Serve::Host::RETIRED_HEADER].should eq("#{previous} forgotten")
          end
          current = response.headers[Burl::Serve::Host::COPY_HEADER]
          answer_and_send(host, gate, response.body, File.join(dir, "f#{round}.burl"), round)
        end
        served_pins(home).should eq(1)
        home.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(1)
        home.db.query_one?("SELECT 1 FROM published_copies WHERE copy_id = :c", current, as: Int64).should eq(1)
      end
    end
  end

  it "will not retire a fork a person made, and says so" do
    with_forking_host do |home, host, gate, active|
      with_scratch_path(".fork") do |path|
        desktop = Burl::Fork.write!(home, active.id, path).copy_id
        response = fork_request(host, gate, active, retire: desktop)
        response.status_code.should eq(200)
        response.headers[Burl::Serve::Host::RETIRED_HEADER].should eq(
          "#{desktop} #{Burl::Fork::Retired::NotServed.message}")
        home.db.query_one?("SELECT 1 FROM published_copies WHERE copy_id = :c", desktop, as: Int64).should eq(1)
      end
    end
  end
end

# REVIEW 1578 Q4 (Paul, 2026-11-19): the phone's picker is fed by a list
# of titles and counts, behind the same code and on only with --forks.
private def titles_request(host, gate, code : String? = nil) : HTTP::Client::Response
  HTTP::Client.get("#{host.base_url}#{Burl::Serve::Host::TITLES_ROUTE}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code || gate.code})
end

describe "Serve's titles route for the phone's picker (plan 1507, DROID-PULL)" do
  it "is refused unless forks are switched on" do
    with_forking_host(forks: false) do |_home, host, gate, _active|
      response = titles_request(host, gate)
      response.status_code.should eq(403)
      response.body.should contain("forking is disabled")
    end
  end

  it "is refused without a current code" do
    with_forking_host do |_home, host, gate, _active|
      titles_request(host, gate, code: "000000").status_code.should eq(401)
    end
  end

  it "lists every note parent first with what a fork of it carries, and no body" do
    with_forking_host do |home, host, gate, active|
      notes = Burl::Notes.new(home.db)
      question = notes.all.find { |n| n.title == "Question" }.not_nil!
      notes.create(question.id, "Under the question", body: "deep")
      home.save

      response = titles_request(host, gate)
      response.status_code.should eq(200)
      rows = JSON.parse(response.body)["notes"].as_a.map do |r|
        {r["title"].as_s, r["parent"].as_s?, r["count"].as_i}
      end
      rows.should eq([
        {"Active", nil, 3},
        {"Question", active.stable_id, 2},
        {"Under the question", question.stable_id, 1},
        {"Outside", nil, 1},
      ])
      JSON.parse(response.body)["notes"][0]["id"].as_s.should eq(active.stable_id)
      response.body.should_not contain("The subtree the phone holds")
      response.body.should_not contain("Ship it")
    end
  end
end

# Plan 285 F1c (the S24 run, note 2134): Deleted and everything in it is
# neither listed for the phone's picker nor forked on request.
private def f1c_section(notes : Burl::Notes) : Burl::Note
  notes.find(notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!).not_nil!
end

describe "Serve's phone routes and Deleted (plan 285 F1c)" do
  it "leaves Deleted and everything in it out of the titles, and counts only what is left" do
    with_forking_host do |home, host, gate, active|
      notes = Burl::Notes.new(home.db)
      question = notes.all.find { |n| n.title == "Question" }.not_nil!
      notes.create(question.id, "Under the question", body: "deep")
      Burl::Deleted.trash!(notes, question.id)
      home.save
      section = f1c_section(notes)

      response = titles_request(host, gate)
      response.status_code.should eq(200)
      rows = JSON.parse(response.body)["notes"].as_a
      rows.map { |r| {r["title"].as_s, r["parent"].as_s?, r["count"].as_i} }.should eq([
        {"Active", nil, 1},
        {"Outside", nil, 1},
      ])
      rows.map(&.["id"].as_s).should_not contain(section.stable_id)
      rows.map(&.["id"].as_s).should_not contain(question.stable_id)
      rows[0]["id"].as_s.should eq(active.stable_id)
    end
  end

  it "will not fork a deleted note, or the Deleted section, and writes no fork" do
    with_forking_host do |home, host, gate, _active|
      notes = Burl::Notes.new(home.db)
      question = notes.all.find { |n| n.title == "Question" }.not_nil!
      Burl::Deleted.trash!(notes, question.id)
      home.save

      [notes.find(question.id).not_nil!, f1c_section(notes)].each do |note|
        response = fork_request(host, gate, note)
        response.status_code.should eq(404)
        response.body.should contain("is in Deleted")
      end
      home.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(0)
    end
  end
end
