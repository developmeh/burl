require "json"
require "todotxt"
require "./set_value"
require "./made"

module BurlRecipe
  # One todo.txt task as a recipe holds it (ADR-0064, ruling 6's `task`):
  # its text with completion, priority and dates taken off, which is what
  # tells it from another task (ruling 7) and how the run panel labels it;
  # the note it is in; its line as written there, by which a verb finds it
  # again; how deep it is indented; and whether it is done. A markdown
  # note's checkbox has `todo` too, the todo.txt line it says.
  record Task, text : String, note : Int64, line : String, depth : Int32 = 0, done : Bool = false, todo : String? = nil, id : String? = nil do
    # The task as a todo.txt line, whatever its note's format.
    def said : String
      todo || line
    end

    # The task as a verb is given it: an object of strings, the hidden
    # argument a set step passes for each item.
    def to_json_any : JSON::Any
      fields = {"text" => JSON::Any.new(text), "note" => JSON::Any.new(note.to_s),
                "line" => JSON::Any.new(line)} of String => JSON::Any
      if said = todo
        fields["todo"] = JSON::Any.new(said)
        fields["depth"] = JSON::Any.new(depth.to_i64)
      end
      id.try { |line_id| fields["id"] = JSON::Any.new(line_id) }
      JSON::Any.new(fields)
    end

    # The task a verb was given, back from `#to_json_any`. Nil when the
    # value is not one.
    def self.from_json_any(value : JSON::Any) : Task?
      text = value["text"]?.try(&.as_s?) || return nil
      note = value["note"]?.try(&.as_s?).try(&.to_i64?) || return nil
      line = value["line"]?.try(&.as_s?) || return nil
      id = value["id"]?.try(&.as_s?)
      if todo = value["todo"]?.try(&.as_s?)
        return TaskSets.checkbox(note, line, todo, (value["depth"]?.try(&.as_i64?) || 0_i64).clamp(0, 1000).to_i, id)
      end
      TaskSets.task(note, line, id) || Task.new(text, note, line, id: id)
    end
  end

  # Tasks, in the order their note lists them (ruling 6's `tasks`).
  record Tasks, all : Array(Task), from : Int32 = 0 do
    include SetValue
    SetValue.held(Task)
    def_equals items

    def label_of(item : Task) : String
      item.text
    end

    def item_word : String
      "task"
    end
  end

  # Reading tasks, and the steps that read or split them (plan 430, RL5;
  # REVIEW 2150 item 1, which Paul answered as written; the split steps are
  # RL8's):
  #
  #     Tasks of {x: note}, or {x: tasks}, then its filters
  #     Rows of {n: note}
  #     Attachments of {n: note}
  #     Notes of {x: note}, or {x: notes}, then its filters
  #     Decompose {x: tasks}, and once for each other list kind
  #     Destructure {r: row}, or {t: task}
  #     Count and Declare, which `Made` holds
  #
  # They write nothing. Each gives tasks, rows, files, notes, a row or a
  # task's parts to bind with `as`, so a later step acts on them.
  # `Attachments of` is RL8 unit 5's, in the words Paul approved (REVIEW
  # 2468 item 5); `Notes of` and a task's parts are 5c's (REVIEW 2772).
  #
  # `Tasks of` is one step for a note or a list, its clause chosen by kind
  # (RL8 unit 5c; Paul, 2026-12-20, plan 2767). Its filters, `with status
  # "open"`, `with project "home"`, `not in [[Filed]]` and `not in [[Filed]]
  # by "Task"`, are joined by `and`, each written once, in any order; a
  # later one drops its `with`. They are read after `Tasks of {x: note}`
  # by a small grammar (`FilterTail`, RL8 unit 6b), so each kind is one
  # signature, whatever the filters. `matching "<query>"` (RL8 unit 6;
  # REVIEW 2774 Q1) asks the host, which reads the query in task search's
  # language.
  module TaskSets
    TASKS    = "tasks.of"
    STATUSES = {"open", "done"}
    ROWS     = "rows.of"
    # `Find table named "..." in {n}`: the rows of the table under the
    # heading of that name, which the host finds (`Run::Host#table_rows`;
    # plan 430, RL9; Paul, 2026-12-21, "so stick with find"). The first of
    # Find's steps: a type to come is a signature beside it, and so is
    # `Find first`, whose result is one of the type and not a list.
    FIND_TABLE  = "find.table"
    ATTACHMENTS = "attachments.of"
    # Splitting a list or a row into names, which reads and writes nothing
    # (RL8, REVIEW 2468 item 1): `Decompose` once per list kind, chosen by
    # the kind of the list it is given, and `Destructure` for a row.
    DECOMPOSE = {Kind::Tasks => "tasks.decompose", Kind::Rows => "rows.decompose",
                 Kind::Notes => "notes.decompose", Kind::Attachments => "attachments.decompose",
                 Kind::Headings => "headings.decompose", Kind::Lines => "lines.decompose",
                 Kind::Codes => "codes.decompose"}
    DESTRUCTURE      = "row.destructure"
    DESTRUCTURE_TASK = "task.destructure"
    DESTRUCTURES     = {DESTRUCTURE, DESTRUCTURE_TASK}
    NOTES            = "notes.of"
    NOTE_STATUSES    = {"archived", "live"}
    READERS          = [TASKS, ROWS, FIND_TABLE, ATTACHMENTS, NOTES, DESTRUCTURE, DESTRUCTURE_TASK] + Find::STEPS + [RowsFrom::NAME] + DECOMPOSE.values + Made::NAMES
    DATE             = /\A\d{4}-\d\d-\d\d\s+/
    PRIORITY         = /\A\([A-Z]\)\s+/

    # `Tasks of`'s filters, each as written first and as written after
    # `and`. The two `not in` forms are one filter: a step takes one.
    FILTERS = [
      [{"with status {s: text}", "and status {s: text}"}],
      [{"with project {p: text}", "and project {p: text}"}],
      [{"not in {n: note}", "and not in {n: note}"},
       {"not in {n: note} by {c: text}", "and not in {n: note} by {c: text}"}],
      [{"matching {m: text}", "and matching {m: text}"}],
      [{"without status {xs: text}", "and without status {xs: text}"}],
      [{"without project {xp: text}", "and without project {xp: text}"}],
    ]

    # `Notes of`'s filters, as `FILTERS` are (RL8 unit 5c): with status
    # "archived" or "live", and with title.
    NOTE_FILTERS = [
      [{"with status {s: text}", "and status {s: text}"}],
      [{"with title {t: text}", "and title {t: text}"}],
      [{"with title like {l: text}", "and title like {l: text}"}],
      [{"with title matching {r: text}", "and title matching {r: text}"}],
      [{"without status {xs: text}", "and without status {xs: text}"}],
      [{"without title {xt: text}", "and without title {xt: text}"}],
      [{"without title like {xl: text}", "and without title like {xl: text}"}],
      [{"without title matching {xr: text}", "and without title matching {xr: text}"}],
    ]

    # The slots of the two reading steps that hold a pattern: a task query,
    # a glob or a regular expression. A value filled into one is words
    # (`Filled`).
    PATTERNS = {TASKS => {"m"}, NOTES => {"l", "r", "xl", "xr"}}

    # Whether step `name`'s slot `slot` holds a pattern.
    def self.pattern?(name : String, slot : String) : Bool
      PATTERNS[name]?.try(&.includes?(slot)) || false
    end

    # The steps, as the vocabulary lists them beside the host's built-ins.
    # Destructure's row clause comes before its task clause, so the step
    # list, which offers a step once by its words, shows the row's.
    def self.signatures : Array(Signature)
      SIGNATURES
    end

    # Built once, on first use, and shared by every vocabulary: a
    # signature never changes, and a vocabulary is built again whenever a
    # verb note changes (RL8 unit 6, burl-coordinator's
    # bench). Callers read it and never change it.
    SIGNATURES = build_signatures

    private def self.build_signatures : Array(Signature)
      tasks_of + [
        Signature.new("Rows of {n: note}", ROWS, Kind::Rows, Origin::BuiltIn),
        Signature.new("Find table named {tb: text} in {n: note}", FIND_TABLE, Kind::Rows, Origin::BuiltIn),
        Signature.new("Attachments of {n: note}", ATTACHMENTS, Kind::Attachments, Origin::BuiltIn),
      ] + Find.signatures + RowsFrom.signatures + notes_of + [
        Signature.new("Destructure {r: row}", DESTRUCTURE, Kind::Row, Origin::BuiltIn),
        Signature.new("Destructure {t: task}", DESTRUCTURE_TASK, Kind::Task, Origin::BuiltIn),
      ] + DECOMPOSE.map { |kind, name| Signature.new("Decompose {x: #{kind.to_s.downcase}}", name, kind, Origin::BuiltIn) } + Made.signatures
    end

    # `Tasks of`, for a note, a list of tasks and a list of notes, its
    # filters read after it (`FilterTail`; RL8 unit 6b): one signature a kind.
    def self.tasks_of : Array(Signature)
      {"note", "tasks", "notes"}.map { |kind| Signature.new("Tasks of {x: #{kind}}", TASKS, Kind::Tasks, Origin::BuiltIn, filters: FILTERS) }.to_a
    end

    # `Notes of`, for a note, a list of notes and a list of tasks, its
    # filters read after it.
    def self.notes_of : Array(Signature)
      {"note", "notes", "tasks"}.map { |kind| Signature.new("Notes of {x: #{kind}}", NOTES, Kind::Notes, Origin::BuiltIn, filters: NOTE_FILTERS) }.to_a
    end

    def self.reader?(name : String) : Bool
      READERS.includes?(name)
    end

    # What each reading step does, as the step list shows it under its row
    # (RL8 unit 5c). No line holds "ren": the step list's golden for "Ren"
    # offers none of them.
    DOCS = {
      TASKS => %(Gives the tasks at the top level of a todo.txt note, open and done, or of each note in a list, or the tasks of a list. ) +
               %(Filters: with status "open" or "done", with project, not in [[note]], ) +
               %(not in [[note]] by "column", matching "+home due:{today}"; without in place of with ) +
               %(leaves them out, as without status "done"; join several with and.),
      ROWS        => "Gives the rows of a note's first table.",
      FIND_TABLE  => "Gives the rows of the table under a note's heading of that name.",
      ATTACHMENTS => "Gives a note's attached files as a list, in the order the note lists them.",
      NOTES       => %(Gives the notes directly under a note, in tree order, archived ones included, or the notes of a list, or the notes a list of tasks is in. ) +
               %(Filters: with title, with title like "2026-??-??", with title matching "Week [0-9]+", ) +
               %(with status "archived" or "live"; without in place of with leaves them out; join them with and.),
      DESTRUCTURE => "Names a row's cells, in column order, or a task's parts by name: #{PARTS.join(", ")}.",
    }

    # The Doc line of reading step `name`.
    def self.doc(name : String) : String?
      name = DESTRUCTURE if name == DESTRUCTURE_TASK
      return "Names the first items of a list, and the rest." if DECOMPOSE.values.includes?(name)
      return RowsFrom::DOC if name == RowsFrom::NAME
      DOCS[name]? || Find::DOCS[name]? || Made.doc(name)
    end

    # The task on todo.txt line `raw` of note `note`, or nil for a blank
    # line, which is no task. `id` is the line's own, so a step finds the
    # task after an earlier one changed its words.
    def self.task(note : Int64, raw : String, id : String? = nil) : Task?
      stripped = raw.lstrip
      return nil if stripped.strip.empty?
      done = stripped.starts_with?("x ")
      Task.new(text(stripped), note, raw, raw.size - stripped.size, done, id: id)
    end

    # The task a markdown note's checkbox line `raw` is, which says the
    # todo.txt line `todo`, `depth` checkboxes deep.
    def self.checkbox(note : Int64, raw : String, todo : String, depth : Int32, id : String? = nil) : Task?
      task(note, todo, id).try(&.copy_with(line: raw, depth: depth, todo: todo))
    end

    # What tells one task from another (ruling 7): the line with its
    # completion mark, its priority and its leading dates taken off, and
    # its spaces collapsed. "x 2026-12-04 2026-12-01 Buy stamps +home" and
    # "(A) Buy stamps +home" are both "Buy stamps +home".
    def self.text(raw : String) : String
      rest = raw.strip
      rest = rest[2..].lstrip if rest.starts_with?("x ")
      2.times do
        rest = rest.sub(PRIORITY, "")
        rest = rest.sub(DATE, "")
      end
      rest = rest.sub(PRIORITY, "")
      rest.split.join(' ')
    end

    # The top-level tasks of `all`, a note's tasks, open and done, each
    # standing for the lines indented under it (RL8 unit 5c, as Open tasks
    # of read a note).
    def self.top(all : Tasks) : Tasks
      Tasks.new(all.items.select(&.depth.zero?))
    end

    # The tasks whose status is `status`, "open" or "done". Raises
    # `Refused` for any other word, which lint marks first.
    def self.with_status(tasks : Tasks, status : String) : Tasks
      raise Refused.new(STATUS_WORDS) unless STATUSES.includes?(status)
      Tasks.new(tasks.items.select { |t| t.done == (status == "done") })
    end

    STATUS_WORDS = %(status is "open" or "done".)

    # The tasks carrying `+project`, named with or without its +.
    def self.with_project(tasks : Tasks, project : String) : Tasks
      tag = "+#{project.lchop('+')}"
      Tasks.new(tasks.items.select { |t| t.text.split.includes?(tag) })
    end

    # The tasks whose text no task of `other` has, done or not, at any
    # depth (ruling 7).
    def self.not_in(tasks : Tasks, other : Tasks) : Tasks
      seen = other.items.map(&.text).to_set
      Tasks.new(tasks.items.reject { |t| seen.includes?(t.text) })
    end

    # The tasks whose text no row of `rows` has in `column`, or in its first
    # column (ruling 7). Raises `Refused` for a column the rows have not
    # got, rather than comparing blanks; `title` names the note. A cell spells
    # a pipe `\|`.
    def self.not_in(tasks : Tasks, rows : Rows, column : String?, title : String) : Tasks
      if column && !rows.columns.includes?(column)
        raise Refused.new("#{title} has no column #{column}; its columns are #{rows.columns.join(", ")}")
      end
      seen = rows.items.map { |row| TaskSets.text(row.key(column)) }.to_set
      Tasks.new(tasks.items.reject { |t| seen.includes?(t.text) || seen.includes?(BurlMd::TableSource.escape(t.text)) })
    end

    NOTE_STATUS_WORDS = %(status is "archived" or "live".)

    # The notes whose status is `status`, "archived" or "live". One in
    # Deleted is neither (burl-coordinator, 2026-12-22). Raises
    # `Refused` for any other word, which lint marks first.
    def self.notes_with_status(notes : Notes, status : String) : Notes
      raise Refused.new(NOTE_STATUS_WORDS) unless NOTE_STATUSES.includes?(status)
      Notes.new(notes.items.select { |n| !n.deleted && n.archived == (status == "archived") })
    end

    # A matching query with each date word after a due key made that day:
    # `due:today`, `due_before:tomorrow`, `-due_after:yesterday` (Paul,
    # 2026-12-21, REVIEW 2786 Q3: "The run's day: today, tomorrow and
    # yesterday after due:, due_before: and due_after: are dates"). `days`
    # is the run's date words. Any other token is left as written.
    DATED = /(?:\A|(?<=\s))(-?(?:due|due_before|due_after)):(today|tomorrow|yesterday)(?=\s|\z)/

    def self.dated(query : String, days : Hash(String, String)) : String
      query.gsub(DATED) { "#{$1}:#{days[$2]}" }
    end

    DUE_KEY = /\A-?(due|due_before|due_after):(.*)\z/

    # Why `token` of a matching query is no filter: a due key with a value
    # that is no day, naming `day` as one to write. Nil for every other
    # token, `due:` alone among them, which keeps any task with a due date.
    def self.no_day(token : String, day : String) : String?
      found = DUE_KEY.match(token) || return nil
      key, value = found[1], found[2]
      return nil if (key == "due" && value.empty?) || day?(value)
      "#{token} is no filter: a due bound is a day, as #{key}:#{day}."
    end

    # The first token of a query as written that `no_day` refuses. A date
    # word after a due key is the run's day, and a token with a brace in it
    # is read only once the run has filled it.
    def self.no_day_written(query : String) : String?
      words = %w[today tomorrow yesterday].to_h { |word| {word, "2000-01-01"} }
      query.split.each do |token|
        next if token.includes?('{')
        no_day(dated(token, words), "today").try { |said| return said }
      end
      nil
    end

    private def self.day?(value : String) : Bool
      return false unless found = value.match(/\A(\d{4})-(\d{2})-(\d{2})\z/)
      Time.utc(found[1].to_i, found[2].to_i, found[3].to_i)
      true
    rescue ArgumentError
      false
    end

    # Whether `task`'s text holds each of `words`, ignoring case: a value in
    # a query is only ever words to look for.
    def self.says?(task : Task, words : Array(String)) : Bool
      text = task.text.downcase
      words.all? { |word| text.includes?(word.downcase) }
    end

    # The tasks of `tasks` that `kept` does not keep, in their order: what
    # `without` gives where `with` gives `kept` (RL8 unit 6c).
    def self.without(tasks : Tasks, kept : Tasks) : Tasks
      Tasks.new(tasks.items - kept.items)
    end

    # The notes of `notes` that `kept` does not keep, in their order.
    def self.without(notes : Notes, kept : Notes) : Notes
      Notes.new(notes.items - kept.items)
    end

    # The notes whose whole title the pattern matches, ignoring case: `?` is
    # one character and `*` any run (REVIEW 2488 Q5; RL8 unit 6c).
    def self.notes_with_title_like(notes : Notes, pattern : Filled) : Notes
      whole = pattern.glob
      Notes.new(notes.items.select { |n| whole.matches?(n.title) })
    end

    # The notes whose whole title the regular expression matches, ignoring
    # case (REVIEW 2488 Q8). Raises `Refused` for one that does not read,
    # which lint marks first.
    def self.notes_with_title_matching(notes : Notes, pattern : Filled) : Notes
      whole = pattern.regex
      Notes.new(notes.items.select { |n| whole.matches?(n.title) })
    rescue ex : ArgumentError
      raise Refused.new(no_regex(pattern.text, ex))
    end

    # ""[a" is no regular expression: missing terminating ] ...".
    def self.no_regex(source : String, ex : Exception) : String
      %("#{source}" is no regular expression: #{ex.message}.)
    end

    # Whether `source` reads as a regular expression; nil when it does,
    # else why not.
    def self.regex_problem(source : String) : String?
      Regex.new(source)
      nil
    rescue ex : ArgumentError
      no_regex(source, ex)
    end

    # The notes titled `title`, ignoring case, as a link matches a title.
    def self.notes_with_title(notes : Notes, title : String) : Notes
      Notes.new(notes.items.select { |n| n.title.compare(title, case_insensitive: true) == 0 })
    end

    # A task's parts, by the names `Destructure` takes (RL8 unit 5c;
    # REVIEW 2772 Q1), in the order its Doc line lists them.
    PARTS = %w[text words project projects context contexts due priority status created completed]

    # The parts that are dates, which bind as dates; the rest are text.
    DATE_PARTS = {"due", "created", "completed"}

    # The kind a part binds as, or nil for a name that is no part.
    def self.part_kind(name : String) : Kind?
      return nil unless PARTS.includes?(name)
      DATE_PARTS.includes?(name) ? Kind::Date : Kind::Text
    end

    # "colour is no part of a task; its parts are text, words, ...".
    def self.no_part(name : String) : String
      return "Leave out _: a task's parts are taken by name, so there is none to pass over." if name == NOTHING
      "#{name} is no part of a task; its parts are #{PARTS.join(", ")}."
    end

    # Task `task`'s part `name`, read from its line by todotxt's parser:
    # empty when the task has not got it (Q2). `words` is its text without
    # +project, @context and key:value; `project` and `context` are the
    # first, `projects` and `contexts` all of them, joined by ", ".
    def self.part(task : Task, name : String) : String
      line = Todotxt.parse_line(task.said)
      case name
      when "text"      then task.text
      when "words"     then words(line.text)
      when "project"   then line.projects.first? || ""
      when "projects"  then line.projects.join(", ")
      when "context"   then line.contexts.first? || ""
      when "contexts"  then line.contexts.join(", ")
      when "due"       then line.due || ""
      when "priority"  then line.priority.try(&.to_s) || ""
      when "status"    then task.done ? "done" : "open"
      when "created"   then line.creation_date || ""
      when "completed" then line.completion_date || ""
      else                  raise Refused.new(no_part(name))
      end
    end

    private def self.words(text : String) : String
      rest = Todotxt.remove_matching(text, Todotxt::PROJECT)
      rest = Todotxt.remove_matching(rest, Todotxt::CONTEXT)
      Todotxt.remove_matching(rest, Todotxt::KEY_VALUE_NOT_URI).split.join(' ')
    end
  end
end
