# One case of one rule of the recipe language's spec (plan note 3173,
# slice 1): a small notebook, and what the recipe in it must do there.
#
# A case file is sections, each begun by a line starting `--- `:
#
#     --- recipe Tidy                    the note under test (the first note)
#     --- todo.txt Inbox                 another note; formats: recipe, todo.txt,
#     --- markdown Jan under Journal     markdown; `under` names a note above it
#     --- attachment a.png on Inbox      a file on a note above
#     --- mark 3                         a mark on line 3 of the note under test
#     --- gray 3                         a gray note there
#     --- fails 4                        the run stops at line 4, saying this
#     --- after Inbox                    a note's whole text after the run
#     --- archived Old                   a note the run archives
#     --- under Box                      the titles of a note's children after the run
#     --- changes nothing
#     --- undone                         taking the run back restores it all; the
#                                        lines name notes that are left over
# and before the run:
#     --- edited Box                     a later text of a note, so it has history
#     --- accept R                       the person accepts that recipe here
#     --- typed Log                      a note's text is then changed
# and after it:
#     --- preview                        `line: why` for each step a preview cannot show
#     --- accepted R                     it is still accepted; `unaccepted R`: it is not
#     --- later Log                      typed after the run, before `undone`
#     --- undo refused                   taking the run back says this
#     --- remarks Plan                   the remarks on a note, one to a line
#     --- files Box                      the files on a note, one to a line
#     --- nothing                        `line: words` for each Find the window says
#                                        finds nothing now
# `NOW` in an expected text is the day the check runs, which a note's own
# `updated` date is.
# A recipe of the guide is taken from it by its first line, never copied:
#     --- guide R = Recipe: Start the day
#     --- example                        what the failing Expect lines say
#
# Every mark and gray note must be listed, and every note the run writes or
# makes must have an `after` or an `archived` section. A case with none of
# these sections runs the note's own `Example:` blocks, which must pass.
module RulesCase
  DAY = Time.utc(2026, 12, 29)

  record Section, head : String, name : String, text : String

  EXPECTING = %w[mark gray fails after archived under changes example undone preview accepted unaccepted later undo remarks files nothing]

  def self.sections(source : String) : Array(Section)
    made = [] of {String, Array(String)}
    source.chomp.split('\n').each do |line|
      if line.starts_with?("--- ")
        made << {line[4..], [] of String}
      elsif last = made.last?
        last[1] << line
      end
    end
    made.map do |(header, lines)|
      head, _, name = header.partition(' ')
      Section.new(head, name, lines.join('\n').rstrip)
    end
  end

  # What the case said and did not happen, or happened and was not said.
  # Empty when it holds.
  def self.check(source : String) : Array(String)
    all = sections(source)
    wrong = [] of String
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      given, expected = all.partition { |s| !EXPECTING.includes?(s.head) }
      made = {} of String => Burl::Note
      given.each do |s|
        next notes.set_body(made[s.name].id, s.text) if s.head.in?("edited", "typed")
        next notes.rename(made[s.name].id, s.text) if s.head == "renamed"
        next Burl::Recipe::Acceptance.new(db.db, notes, "device-a").accept!(made[s.name].id) if s.head == "accept"
        if s.head == "attachment"
          file, _, owner = s.name.partition(" on ")
          Burl::Attachments.new(db.db).add(made[owner].id, file, s.text.to_slice, ("image/png" if file.ends_with?(".png")))
          next
        end
        name, _, first = s.name.partition(" = ")
        title, _, parent = name.partition(" under ")
        format = s.head == "todo.txt" ? "todotxt" : s.head
        above = parent.empty? ? nil : made[parent].id
        next made[title] = notes.create(above, title, RulesGuide.blocks[first], format: "recipe") if s.head == "guide"
        made[title] = notes.create(above, title, s.text, format: format)
      end
      under_test = notes.find(made.first_value.id).not_nil!
      if expected.empty? && given.none?(&.head.== "guide")
        wrong = examples(notes, under_test)
      elsif !expected.empty? && expected.all?(&.head.== "example")
        said = expected.flat_map(&.text.lines)
        got = examples(notes, under_test)
        fits = got.size == said.size && got.zip(said).all? { |g, s| g.includes?(s.inspect) }
        wrong << "examples said #{got}, not #{said}" unless fits
      else
        wrong = expectations(db, notes, under_test, expected, given.any?(&.head.== "guide"))
      end
    end
    wrong
  end

  private def self.expectations(db, notes, note, expected, guide : Bool) : Array(String)
    wrong = [] of String
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    marks = Burl::Recipe.marks(note.body, note.format, vocabulary, note.id)
    found = marks.map { |i| unmarked("#{i.info ? "gray" : "mark"} #{i.line}: #{i.message}") }.sort!
    said = expected.select { |s| s.head.in?("mark", "gray") }.map { |s| "#{s.head} #{s.name}: #{s.text}" }.sort!
    wrong << "marks: said #{said}, found #{found}" unless found == said

    expected.select(&.head.in?("accepted", "unaccepted")).each do |s|
      found_note = notes.all.find { |n| n.title == s.name }
      held = found_note ? Burl::Recipe::Acceptance.new(db.db, notes, "device-a").accepted?(found_note.id) : false
      wrong << "#{s.name} is #{held ? "accepted" : "not accepted"}" unless held == (s.head == "accepted")
    end
    expected.find(&.head.== "preview").try { |s| wrong.concat(previewed(notes, note, vocabulary, s.text.lines)) }
    expected.find(&.head.== "nothing").try do |s|
      said = Burl::Recipe::NamePass.read(notes, note.body, note.format, note.id, DAY).nothing.map { |n| "#{n.line}: #{n.message}" }
      wrong << "finds nothing: said #{said}, not #{s.text.lines}" unless said == s.text.lines
    end
    runs = expected.reject { |s| s.head.in?("mark", "gray", "accepted", "unaccepted", "preview", "nothing") }
    return wrong if runs.empty? && !guide
    plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
    return wrong << "did not plan: #{plan}" if plan.is_a?(String)
    before = notes.all.to_h { |n| {n.id, n} }
    versions = notes.all.to_h { |n| {n.id, readable(db, n)} }
    run = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY)
    run.conditions = Burl::Recipe::Run.conditions(BurlRecipe::Parser.note(note.body)) if note.format == "recipe"
    run.run!

    failed = run.records.find(&.outcome.failed?)
    if stop = runs.find { |s| s.head == "fails" }
      got = failed ? "#{failed.step.line}: #{failed.reason}" : "no failure"
      wrong << "fails: said #{stop.name}: #{stop.text}, got #{got}" unless got == "#{stop.name}: #{stop.text}"
    elsif failed
      wrong << "the run failed at line #{failed.step.line}: #{failed.reason}"
    end
    wrong.concat(written(notes, before, runs.reject(&.head.in?("later", "undo", "remarks", "files"))))
    runs.select(&.head.== "files").each do |s|
      id = notes.all.find! { |n| n.title == s.name }.id
      has = notes.attachments.list(id).map(&.filename)
      wrong << "files of #{s.name} are #{has}, not #{s.text.lines}" unless has == s.text.lines
    end
    runs.select(&.head.== "remarks").each do |s|
      id = notes.all.find! { |n| n.title == s.name }.id
      said = Burl::Annotations.new(db.db).of(id).map(&.text)
      wrong << "remarks of #{s.name} are #{said}, not #{s.text.lines}" unless said == s.text.lines
    end
    runs.select(&.head.== "later").each do |s|
      notes.set_body(notes.all.find! { |n| n.title == s.name }.id, s.text)
    end
    if s = runs.find(&.head.== "undo")
      begin
        run.undo!
        wrong << "the run was taken back"
      rescue ex
        wrong << "undo said #{ex.message.inspect}" unless ex.message == s.text
      end
    end
    runs.find(&.head.== "undone").try { |s| wrong.concat(undone(db, notes, run, before, versions, s.text.lines)) }
    wrong
  end

  # Takes the run back: every note there before it reads and stands as it
  # did, its earlier versions still read, and no note is left over but the
  # ones `left` names.
  private def self.undone(db, notes, run, before, versions, left : Array(String)) : Array(String)
    run.undo!
    wrong = [] of String
    now = notes.all
    before.each do |id, was|
      is = now.find { |n| n.id == id }
      next wrong << "#{was.title} is gone" unless is
      {% for field in %w[title body parent_id sort_key archived?] %}
        wrong << "#{was.title} {{field.id}}: #{was.{{field.id}}.inspect}, now #{is.{{field.id}}.inspect}" unless is.{{field.id}} == was.{{field.id}}
      {% end %}
      lost = versions[id] - readable(db, is)
      wrong << "#{was.title} lost #{lost.size} earlier texts" unless lost.empty?
    end
    new = now.reject { |n| before.has_key?(n.id) }.map(&.title)
    wrong << "left over: #{new}, not #{left}" unless new == left
    wrong
  end

  # The text of every version in `note`'s history that can still be read.
  private def self.readable(db, note : Burl::Note) : Array(String)
    Burl::NoteHistory.list(db.db, db.merkle, note.stable_id).compact_map do |item|
      item.entry.version.try { |v| db.merkle.note_object?(v).try { |o| db.merkle.body_of(o) } }
    end.uniq!
  end

  # What a preview says it cannot show yet, line by line; it writes nothing.
  private def self.previewed(notes, note, vocabulary, lines : Array(String)) : Array(String)
    plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
    return ["did not plan: #{plan}"] if plan.is_a?(String)
    before = notes.all.map { |n| {n.id, n.title, n.body} }
    said = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY).preview.compact_map do |sight|
      sight.reason.try { |reason| "#{sight.step.line}: #{reason}" }
    end
    wrong = [] of String
    wrong << "the preview wrote" unless before == notes.all.map { |n| {n.id, n.title, n.body} }
    wrong << "preview said #{said}, not #{lines}" unless said == lines
    wrong
  end

  # A body as the case writes it: without the line ids a run puts in links.
  private def self.unmarked(body : String) : String
    body.rstrip.gsub(/::[0-9a-f-]{32,36}\]\]/, "]]")
  end

  private def self.written(notes, before, runs) : Array(String)
    wrong = [] of String
    now = notes.all
    named = runs.select { |s| s.head.in?("after", "archived") }
    listed = runs.select { |s| s.head == "under" }.flat_map { |s| s.text.lines }
    now.each do |n|
      was = before[n.id]?
      same = was && was.body == n.body && was.title == n.title && was.archived? == n.archived? && was.parent_id == n.parent_id
      next if same || named.any? { |s| s.name == n.title } || n.title.in?(listed)
      wrong << "#{n.title} was written and the case does not say so: #{n.body.inspect}"
    end
    runs.select { |s| s.head == "under" }.each do |s|
      parent = now.find { |n| n.title == s.name }
      has = parent ? notes.children(parent.id).map(&.title) : [] of String
      wrong << "under #{s.name} are #{has}, not #{s.text.lines}" unless has == s.text.lines
    end
    named.each do |s|
      note = now.find { |n| n.title == s.name }
      next wrong << "there is no note #{s.name}" unless note
      if s.head == "archived"
        wrong << "#{s.name} was not archived" unless note.archived?
      elsif unmarked(note.body) != s.text.gsub("NOW", Time.local.to_s("%F"))
        wrong << "#{s.name} reads #{unmarked(note.body).inspect}, not #{s.text.inspect}"
      end
    end
    wrong
  end

  private def self.examples(notes, note) : Array(String)
    blocks = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(note.body))
    return ["the case expects nothing: no expectation section and no Example: block"] if blocks.empty?
    dir = File.tempname("burl-rules", "")
    Dir.mkdir_p(dir)
    begin
      blocks.flat_map do |block|
        result = Burl::Recipe::ExampleRun.new(notes, Burl::Recipe::Vocabulary.of(notes), note, block.line, DAY, dir).run!
        next [] of String if result.passed?
        said = result.checks.reject(&.verdict.truth).map(&.verdict.says)
        ["the example on line #{block.line} did not pass: #{result.reason} #{result.issues.map(&.message)} #{said}"]
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
