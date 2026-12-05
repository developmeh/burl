require "html"

module Burl
  # The names a published page gives a site to style by (plan 2061, design
  # note 2172; the draft shape is note 2174). Paul, 2026-12-05: the export
  # should carry enough that a site can put Tailwind or Sass over it after
  # it is published. The names are a draft that settles while he plays,
  # not a promise yet.
  #
  # Each helper here runs on cmark's HTML for a markdown body, after the
  # question cards and code links are back in place, and adds a name or an
  # id to what cmark wrote. None of them changes what the page says.
  module HtmlExport
    # `html` with an `id` on every heading that has none, made from its
    # words as GitHub makes them, so `page.html#install` lands on Install.
    # A repeated heading gets `-1`, `-2` after the first, as on GitHub. A
    # question card's grey "pick one" tag is not part of its words.
    def self.heading_ids(html : String) : String
      taken = Hash(String, Int32).new(0)
      html.gsub(/<h([1-6])((?: [^>]*)?)>(.*?)<\/h\1>/m) do |whole, match|
        next whole if match[2].includes?(" id=\"")
        words = match[3].gsub(/<span class="burl-question-kind">.*?<\/span>/m, "")
        slug = heading_slug(words)
        seen = taken[slug]
        taken[slug] += 1
        id = seen.zero? ? slug : "#{slug}-#{seen}"
        %(<h#{match[1]} id="#{HTML.escape(id)}"#{match[2]}>#{match[3]}</h#{match[1]}>)
      end
    end

    # A heading's words as an id: tags dropped, lowercased, everything but
    # letters, digits, `-` and `_` dropped, and each space a `-`.
    def self.heading_slug(inner_html : String) : String
      text = HTML.unescape(inner_html.gsub(/<[^>]*>/, ""))
      slug = String.build do |io|
        text.downcase.each_char do |char|
          if char.letter? || char.number? || char == '-' || char == '_'
            io << char
          elsif char == ' '
            io << '-'
          end
        end
      end
      slug.empty? ? "section" : slug
    end

    # `html` with `burl-task` on every task item cmark wrote, and
    # `burl-task--done` on a ticked one. A loose list puts a `<p>` between
    # the item and its box.
    def self.task_names(html : String) : String
      html.gsub(/<li((?: data-sourcepos="[^"]*")?)>(\s*(?:<p(?: [^>]*)?>)?)<input type="checkbox"( checked="")?/) do |_, match|
        names = match[3]? ? "burl-task burl-task--done" : "burl-task"
        %(<li class="#{names}"#{match[1]}>#{match[2]}<input type="checkbox"#{match[3]?})
      end
    end

    # `html` with `burl-link burl-link--note` on every link to another page
    # of this export, so a site can draw a link between notes apart from a
    # link out to the web.
    def self.note_link_names(html : String, site : Site) : String
      html.gsub(/<a href="([^"]*)">/) do |whole, match|
        site.page_href?(HTML.unescape(match[1])) ? %(<a class="burl-link burl-link--note" href="#{match[1]}">) : whole
      end
    end

    # Whether a markdown body opens with its own level-one heading, which
    # then stands as the page's heading in place of the note's title, so
    # the page does not show two (note 2064, gap 2).
    def self.opens_with_heading?(note : Note) : Bool
      return false unless note.format == "markdown"
      first = note.body.each_line.find { |line| !line.strip.empty? }
      !first.nil? && first.matches?(/\A {0,3}#[ \t]+\S/)
    end
  end
end
