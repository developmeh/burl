require "./spec_helper"

# #563, ADR-0044: the spans on the database and reintegration seams.
#
# **Every example here is written against one of the ADR's refusals**,
# because the things that can go wrong with instrumentation are not the
# things that go wrong with features. A span that is absent is a gap
# somebody notices; a span that is *present and says too much* is a
# person's notes on somebody else's host, and nothing about the program
# behaves differently when it happens. So the assertions are: it fires,
# it fires nowhere when tracing is off, it carries the connection state
# exactly where §2 says and nowhere else, it never carries content, and
# it did not move the ordering it was wrapped around.
#
# ## The trap this file is built to avoid
#
# `Burl::Trace.tracer` is **process state**. An example that installs a
# collecting tracer and does not put the old one back leaves every
# subsequent example in this suite exporting into a dead array -- which
# is invisible, because nothing reads it. `Trace.with_tracer` restores
# through an `ensure`, and `.collecting` below is the only way this file
# installs one.

# Runs `yield` with a collecting tracer installed and hands back every
# span it sank, in the order they finished.
#
# Spans arrive at the sink from `Tracer#span`'s `ensure`, so a nested
# span is sunk *before* its parent -- which is the order a trace
# backend expects and is worth knowing when reading a failure here.
private def collecting(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  sink = ->(span : Burl::OTel::Span) { collected << span; nil }
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) do
    yield
  end
  collected
end

private def span_named(spans : Array(Burl::OTel::Span), name : String) : Burl::OTel::Span
  spans.find { |span| span.name == name } ||
    raise "no #{name.inspect} span among #{spans.map(&.name).uniq!}"
end

# Every string a span would put on the wire: its name, its attribute
# keys and values, and the same for each of its events.
private def emitted_strings(span : Burl::OTel::Span) : Array(String)
  strings = [span.name, span.status_description]
  span.attributes.each do |key, value|
    strings << key
    strings << value.to_s
  end
  span.events.each do |event|
    strings << event.name
    event.attributes.each do |key, value|
      strings << key
      strings << value.to_s
    end
  end
  strings
end

describe "database and reintegration spans (#563)" do
  describe "burl.db.save" do
    it "emits a span when a tracer is installed" do
      with_test_db do |db|
        spans = collecting { db.save }

        save = span_named(spans, "burl.db.save")
        save.ended?.should be_true
        save.duration_nanos.not_nil!.should be >= 0
        # The identity, hashed. Without it a span cannot be joined to
        # the notebook it is about, which is most of what #563 wants.
        save.attributes["burl.db.path_hash"].should eq(Burl::Trace::Db.path_hash(db.path))
        save.attributes["burl.trace.session_id"].should eq(Burl::Trace::Db::SESSION_ID)
      end
    end

    it "emits nothing at all through the disabled default" do
      # ADR-0044's consequences: *"the disabled path must cost
      # nothing"*. This is the example that proves the feature is free,
      # and it needs a **positive control** or it is satisfied by a
      # tracer that never fires at all -- so the same work runs twice,
      # once instrumented and once not, and the instrumented arm must
      # produce something for the uninstrumented arm's silence to mean
      # anything.
      collected = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { collected << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      with_test_db do |db|
        with_scratch_path do |copy_path|
          Burl::Trace.with_tracer(tracer) { db.save }
          # The control: this work does emit.
          collected.map(&.name).should contain("burl.db.save")
          under_tracer = collected.size

          # ...and `with_tracer` put the disabled singleton back, which
          # is the process-state half. Asserted rather than assumed: a
          # leak here would make every later example in the suite export
          # into this array.
          Burl::Trace.active?.should be_false

          db.save
          db.compact!
          db.save_copy_to(copy_path)
          collected.size.should eq(under_tracer)
        end
      end
    end
  end

  describe "ADR-0044 §2: where the connection state attaches" do
    it "is on burl.db.open and burl.db.close and not on burl.db.save" do
      # `page_count` stands for the whole eight-PRAGMA set: it is a
      # `ConnectionState` field that only `Trace::Db.write` emits, so
      # its presence is exactly "the state was read for this span".
      with_scratch_path do |path|
        spans = collecting do
          db = Burl::Database.create(path)
          db.save
          db.close
        end

        open_span = span_named(spans, "burl.db.open")
        open_span.attributes["burl.db.verb"].should eq("create")
        open_span.attributes.has_key?("burl.db.page_count").should be_true
        open_span.attributes.has_key?("burl.db.user_version").should be_true
        open_span.attributes.has_key?("burl.db.data_version").should be_true

        close_span = span_named(spans, "burl.db.close")
        close_span.attributes.has_key?("burl.db.page_count").should be_true

        # Eight PRAGMAs on every save would be an instrument that
        # changed what it measured. Every save span in the run, not just
        # the first -- `.create` issues one of its own.
        saves = spans.select { |span| span.name == "burl.db.save" }
        saves.should_not be_empty
        saves.each do |save|
          save.attributes.has_key?("burl.db.page_count").should be_false
          save.attributes.has_key?("burl.db.freelist_count").should be_false
          save.attributes.has_key?("burl.db.data_version").should be_false
        end
      end
    end

    it "attaches the state to a span that ends in an error" do
      with_test_db do |db|
        File.delete(db.path)

        spans = collecting do
          expect_raises(Burl::Database::NotFoundError) { db.save }
        end

        save = span_named(spans, "burl.db.save")
        save.status_code.should eq(Burl::OTel::StatusCode::Error)
        save.attributes.has_key?("burl.db.page_count").should be_true
        # The file is gone and the handle is not: exactly the pair #563
        # could not describe.
        save.attributes.has_key?("burl.db.file_bytes").should be_false
      end
    end
  end

  describe "ADR-0044 §1: the documented ordering in #save" do
    it "refuses before the counter moves, with the span outside both" do
      # Two reorderings, one example, and each of them is a real edit
      # somebody could make while adding or moving instrumentation:
      #
      # - `@saves_issued += 1` above the `NotFoundError` refusal makes
      #   `saves_issued` move here, and it must not: S3a put the counter
      #   after the refusal on purpose.
      # - the span opened *below* the refusal (the obvious way to write
      #   it if you are thinking about "the work") makes the refused
      #   save emit nothing, and a refusal is the case a trace is most
      #   wanted for.
      #
      # **What this cannot catch, said rather than papered over:** it
      # does not witness the counter staying *above* `#with_exclusive_file`.
      # Both orderings of those two produce an incremented counter and
      # one `burl.db.save` span, and the only observable difference is
      # under a contended lock whose failure (`CheckpointBusy`) this
      # suite has no way to provoke on demand. That half is carried by
      # the comment in `#save` and by nothing here.
      with_test_db do |db|
        db.save
        before = db.saves_issued
        before.should be > 0
        File.delete(db.path)

        spans = collecting do
          expect_raises(Burl::Database::NotFoundError) { db.save }
        end

        db.saves_issued.should eq(before)
        span_named(spans, "burl.db.save").status_code
          .should eq(Burl::OTel::StatusCode::Error)
      end
    end
  end

  describe "burl.db.migrate" do
    it "emits one child span per ladder step, parented on the migrate span" do
      with_test_db do |db|
        spans = collecting { Burl::Migrate.run(db.db) }

        migrate = span_named(spans, "burl.db.migrate")
        # The pair, not either alone: `to_version` is a constant of this
        # binary and says nothing on its own, and the whole #542 shape
        # is the two disagreeing.
        migrate.attributes["burl.db.migrate.from_version"]
          .should eq(Burl::Migrate::CURRENT_VERSION.to_i64)
        migrate.attributes["burl.db.migrate.to_version"]
          .should eq(Burl::Migrate::CURRENT_VERSION.to_i64)
        migrate.attributes["burl.db.migrate.migrated"].should eq(false)

        steps = spans.select { |span| span.name == "burl.db.migrate.step" }
        steps.should_not be_empty
        steps.each do |step|
          step.parent_span_id.should eq(migrate.span_id)
          step.trace_id.should eq(migrate.trace_id)
        end
        # The labels are burl's own version names and never a row.
        steps.map { |step| step.attributes["burl.db.migrate.step"] }.should contain("v25")
      end
    end

    it "parents the ladder on the open it happened inside" do
      with_scratch_path do |path|
        Burl::Database.create(path).close

        spans = collecting { Burl::Database.open(path).close }

        open_span = span_named(spans, "burl.db.open")
        span_named(spans, "burl.db.migrate").parent_span_id.should eq(open_span.span_id)
      end
    end
  end

  describe "ADR-0044 §3: a span carries measurements and never content" do
    it "carries no note title or body in any attribute of any span" do
      # The guard. It drives the seams that actually touch a person's
      # words -- a save, a compaction, a snapshot, a dry-run report and
      # a real drain -- and then reads every string every one of those
      # spans would put on the wire.
      #
      # Distinctive on purpose: a title of "Alpha" would be found inside
      # unrelated hex by accident and a title that appeared nowhere
      # would make this pass for the wrong reason.
      title = "Zarquon9f31TitleMarker"
      body = "Zarquon9f31BodyMarker the quick brown fox"

      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          notes.create(nil, title, body: body)
          home.save
          home.save_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          copy_notes = Burl::Notes.new(copy.db)
          theirs = copy_notes.all.find { |note| note.title == title }.not_nil!
          # **Both a rename and a body edit, and the rename is not
          # decoration.** A drain that only changes bodies produces a
          # `Report` whose `notes` array is EMPTY, and a guard scanning
          # for a title then passes against a mutant that maps that
          # array onto an attribute -- measured, 2026-09-24: adding
          # `span.attributes["burl.import.notes"] = report.notes.map(&.title)`
          # left this example green. A refusal about titles has to be
          # measured over a population that contains one.
          copy_notes.rename(theirs.id, "#{title} renamed")
          copy_notes.set_body(theirs.id, "#{body}\nZarquon9f31BodyMarker edited")
          copy.save
          copy.close

          spans = collecting do
            home.save
            home.compact!
            Burl::Import.report(home, copy_path)
            home.import_from!(copy_path)
            home.save_copy_to(copy_path + ".second")
          end

          # A probe whose finding is an absence needs a case that
          # produces a presence: without these the loop below is
          # satisfied by an empty span list, and the title half of it by
          # a drain that touched no note row.
          spans.size.should be > 5
          report = span_named(spans, "burl.import.report")
          report.attributes["burl.import.notes_changed"].should eq(1_i64)
          report.attributes["burl.import.blocks_changed"].as(Int64).should be > 0
          spans.map(&.name).uniq!.sort!.should eq([
            "burl.db.close", "burl.db.compact", "burl.db.migrate",
            "burl.db.migrate.step", "burl.db.open", "burl.db.save",
            "burl.db.snapshot", "burl.import.apply", "burl.import.report",
          ])
          spans.sum { |span| span.attributes.size }.should be > 20

          spans.each do |span|
            emitted_strings(span).each do |emitted|
              emitted.includes?(title).should be_false
              emitted.includes?("Zarquon9f31BodyMarker").should be_false
            end
          end
        end
      end
    end

    it "carries the path as a hash and not as a path" do
      # §3's one hard case. The default is the private one; the door is
      # `BURL_TRACE_PATHS=1` and it is not open here.
      Burl::Trace::Db.paths_permitted?.should be_false

      with_test_db do |db|
        spans = collecting { db.save }

        save = span_named(spans, "burl.db.save")
        save.attributes.has_key?("burl.db.path").should be_false
        emitted_strings(save).each do |emitted|
          emitted.includes?(db.path).should be_false
          emitted.includes?(File.basename(db.path)).should be_false
        end
      end
    end

    it "reports a drain in counts and booleans only" do
      # `Report` holds a `NoteChange` per touched note, with that note's
      # title and stable id in it. The span holds the *size* of that
      # array. This is the example that would go red if somebody
      # attached the list.
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          created = notes.create(nil, "Alpha", body: "one\ntwo")
          home.save
          home.save_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          copy_notes = Burl::Notes.new(copy.db)
          theirs = copy_notes.all.find { |note| note.stable_id == created.stable_id }.not_nil!
          copy_notes.rename(theirs.id, "Alpha renamed")
          copy.save
          copy.close

          spans = collecting { Burl::Import.report(home, copy_path) }

          report = span_named(spans, "burl.import.report")
          report.attributes["burl.import.notes_changed"].should eq(1_i64)
          report.attributes["burl.import.conflict_count"].should eq(0_i64)
          report.attributes["burl.import.nothing_to_do"].should eq(false)
          report.attributes.has_key?("burl.import.copy_id").should be_false
          report.attributes.has_key?("burl.import.base_root").should be_false
          emitted_strings(report).each do |emitted|
            emitted.includes?("Alpha").should be_false
          end
        end
      end
    end
  end
end
