require "html"
require "todotxt"
require "./bad_dates"
require "./wiki_links"

module Burl
  # A todo.txt note on a published page, drawn as burl-ui's reading view
  # draws it (plan 285, BUG EXPORTKINDS; Paul, 2026-11-18: publishing
  # *"should make it look like it does in burl following the same
  # rendering"*). Each line is read by the todotxt shard, as burl-ui reads
  # it, and drawn by `App#todo_spans`' rules (`ui/src/burl_ui/app_todotxt.cr`):
  #
  # - `[ ]`, or `[x]` muted on a done task;
  # - the priority, unless the line writes it as `pri:A`, muted on a done
  #   task;
  # - then the description, word by word: a `+project` the line lists in
  #   the link colour, an `@context` in the qualifier colour, a `key:value`
  #   the line reads as a pair in the code colour, a URL as a link, and
  #   everything muted on a done task. Dates are not drawn, as burl-ui
  #   draws none.
  #
  # A `[[link]]` is resolved as everywhere else on the page, and drawn
  # with its label alone. The page stays read-only, and the note's raw
  # text goes to File > Export (Paul: *"Export is not publish"*).
  module HtmlExport
    # The URL a whole token is, in the narrow form this page links:
    # `http` or `https`, ending in neither the trailing punctuation
    # burl-ui's `ExternalLinks::TRAILING` backs off nor an unbalanced `)`.
    # burl-ui links more schemes; this never links a token burl-ui would
    # not, and at worst leaves an unusual one as text.
    TODO_URL      = /\Ahttps?:\/\/\S+\z/
    TODO_TRAILING = ".,:;!?'\"*_~"

    # The wave under a date that is not a date (note 2910), in the red of
    # burl-ui's. On the phone's page alone, and written on the date itself,
    # so the stylesheet every published page carries stays as it was.
    TODO_BAD_DATE = %(<span class="burl-todo-baddate" style="text-decoration: underline wavy #c82828">)

    # `body` as a list of tasks, one per line; a blank line stays a gap.
    def self.todo_html(body : String, site : Site) : String
      String.build do |io|
        io << "<ul class=\"burl-todo\">\n"
        body.split('\n').each do |line|
          if line.strip.empty?
            io << "<li class=\"burl-todo-gap\">&nbsp;</li>\n"
          else
            io << todo_line_html(Todotxt.parse_line(line), site) << '\n'
          end
        end
        io << "</ul>\n"
      end
    end

    private def self.todo_line_html(todo : Todotxt::TodoLine, site : Site) : String
      done = todo.done
      indent = todo.layout.indent.gsub('\t', "    ").size
      String.build do |io|
        io << "<li" << (done ? " class=\"burl-todo-done\"" : "")
        io << " style=\"margin-left: " << indent << "ch\"" if indent > 0
        io << "><span class=\"burl-todo-mark\">" << (done ? "[x]" : "[ ]") << "</span> "
        if (priority = todo.priority) && !todo.layout.priority_at.key_value?
          io << "<span class=\"burl-todo-priority\">(" << priority << ")</span> "
        end
        todo_text_html(io, todo, site)
        io << "</li>"
      end
    end

    # The description: each `[[link]]` whole, every other run word by
    # word, coloured as `App#todo_spans` colours it.
    private def self.todo_text_html(io : IO, todo : Todotxt::TodoLine, site : Site) : Nil
      text = todo.text
      bad = site.answerable ? BadDates.of(todo) : [] of BadDates::BadDate
      pos = 0
      WikiLinks.extract(text).each do |ref|
        todo_words_html(io, todo, text[pos...ref.start], bad)
        io << escaped_link(ref, site.resolve(ref), text)
        pos = ref.end_index
      end
      todo_words_html(io, todo, text[pos..], bad)
    end

    private def self.todo_words_html(io : IO, todo : Todotxt::TodoLine, run : String, bad : Array(BadDates::BadDate)) : Nil
      run.split(' ').each_with_index do |word, i|
        io << ' ' unless i.zero?
        next if word.empty?
        if todo.done
          io << HTML.escape(word)
        elsif kind = todo_tag(todo, word)
          io << "<span class=\"burl-todo-" << kind << "\">" << HTML.escape(word) << "</span>"
        elsif todo_pair?(todo, word)
          io << "<span class=\"burl-todo-pair\">"
          todo_pair_html(io, word, bad)
          io << "</span>"
        elsif todo_url?(word)
          io << "<a href=\"" << HTML.escape(word) << "\">" << HTML.escape(word) << "</a>"
        else
          io << HTML.escape(word)
        end
      end
    end

    # A pair's text, its value marked when it is one of the line's `bad`
    # dates. Each is taken out as it is marked, so a second `due:` is not.
    private def self.todo_pair_html(io : IO, word : String, bad : Array(BadDates::BadDate)) : Nil
      key, _, value = word.partition(':')
      at = bad.index { |date| date.key == key && date.value == value }
      unless at
        io << HTML.escape(word)
        return
      end
      bad.delete_at(at)
      io << HTML.escape(key) << ':' << TODO_BAD_DATE << HTML.escape(value) << "</span>"
    end

    # "project" or "context" when the line itself lists the word as one,
    # as `TaskList.tag_of_token` decides: membership, not a leading sigil,
    # so "C++" and an email address stay prose.
    private def self.todo_tag(todo : Todotxt::TodoLine, word : String) : String?
      return nil if word.size < 2
      name = word[1..]
      case word[0]
      when '+' then todo.projects.includes?(name) ? "project" : nil
      when '@' then todo.contexts.includes?(name) ? "context" : nil
      end
    end

    # Whether the word is one of the line's own pairs, as
    # `App#todo_pair_token?` asks: `key:value` equal to an entry of
    # `todo.pairs`, never the shape alone.
    private def self.todo_pair?(todo : Todotxt::TodoLine, word : String) : Bool
      key, sep, value = word.partition(':')
      !sep.empty? && !value.empty? && todo.pairs[key]? == value
    end

    private def self.todo_url?(word : String) : Bool
      return false unless TODO_URL.matches?(word)
      return false if TODO_TRAILING.includes?(word[-1])
      word.count('(') >= word.count(')')
    end
  end
end
