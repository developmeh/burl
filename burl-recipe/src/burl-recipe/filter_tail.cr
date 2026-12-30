module BurlRecipe
  # A reading step's filters, read after its pattern (RL8 unit 6b; design
  # note 2788). `Tasks of [[Inbox]] with status "open" and project "home"`
  # reads `Tasks of {x: note}` as a prefix, then each filter in the order
  # written, each at most once (Paul, plan 2767 Q3): the first as its first
  # form (`with status {s: text}`, `not in {n: note}`, `matching {m:
  # text}`), each later one after `and` (`and status {s: text}`). The values
  # fill the slots the forms name, the ones `Run#read_set` and the linter
  # read, so a step reads as one signature for every order of its filters.
  module FilterTail
    # What a step's filters read as. `slots` are the pattern's and every
    # filter's, nil when a filter does not read; `words` are the indices of
    # the step's own words, which the verb ink draws; `problem` is why the
    # filters do not read, with the first and last token it is about.
    record Read, slots : Array({Slot, Token})?, words : Array(Int32), problem : {String, Int32, Int32}? = nil

    # A value to write after a filter, by its first word: the mark for a
    # filter written with none names one.
    EXAMPLES = {"status" => %("open"), "project" => %("home"), "title" => %("Garden"),
                "not" => "[[Filed]]", "matching" => %("+home")}

    # `tokens` read as `sig`'s pattern and its filters, or nil when they do
    # not start with its pattern.
    def self.read(sig : Signature, tokens : Array(Token)) : Read?
      base = sig.elements.size
      return nil if tokens.size < base
      slots = [] of {Slot, Token}
      words = [] of Int32
      sig.elements.each_with_index do |element, k|
        token = tokens[k]
        case element
        in String
          return nil unless word?(token, element)
          words << k
        in Slot
          slots << {element, token}
        end
      end
      tail(sig, tokens, base, slots, words)
    end

    private def self.tail(sig : Signature, tokens : Array(Token), at : Int32,
                          slots : Array({Slot, Token}), words : Array(Int32)) : Read
      used = Set(Int32).new
      while at < tokens.size
        unless used.empty?
          unless word?(tokens[at], "and")
            return Read.new(nil, words, unknown(sig, tokens, at))
          end
          return Read.new(nil, words, {"and needs a filter after it.", at, at}) if at + 1 >= tokens.size
        end
        found = form_at(sig, tokens, at, used.empty?)
        return Read.new(nil, words, unknown(sig, tokens, at)) unless found
        filter, elements, short = found
        if short
          return Read.new(nil, words, {needs_value(elements), at, tokens.size - 1})
        end
        if used.includes?(filter)
          return Read.new(nil, words, {"#{name(elements)} is written twice; write each filter once.", at, at + elements.size - 1})
        end
        used << filter
        elements.each_with_index do |element, k|
          element.is_a?(Slot) ? slots << {element, tokens[at + k]} : words << at + k
        end
        at += elements.size
      end
      Read.new(slots, words)
    end

    # Whether `verb` reads as `sig`'s pattern followed by one or more of its
    # filters, a slot wherever they have one: the words of a step burl reads
    # itself, whatever the kinds of the verb's slots.
    def self.spelled?(sig : Signature, verb : Signature) : Bool
      return false if sig.filters.empty? || verb.elements.size <= sig.elements.size
      # The verb's own words as a step's words, and each slot as a value.
      tokens = verb.elements.map do |element|
        element.is_a?(String) ? Token.new(TokenKind::Word, element, 0, 0) : Token.new(TokenKind::Quoted, "", 0, 0)
      end
      filled = read(sig, tokens).try(&.slots) || return false
      filled.size == verb.slots.size && filled.all?(&.[1].kind.quoted?)
    end

    # The filter whose form reads at `at`, its form's elements, and whether
    # the step ends before the form's values: the longest form that fits,
    # so `not in [[Filed]] by "Task"` reads with its column.
    private def self.form_at(sig : Signature, tokens : Array(Token), at : Int32, first : Bool) : {Int32, Array(String | Slot), Bool}?
      best = nil.as({Int32, Array(String | Slot), Bool}?)
      sig.filters.each_with_index do |forms, k|
        forms.each do |(head, later)|
          elements = Pattern.elements(first ? head : later)
          fit = fits(elements, tokens, at) || next
          best = {k, elements, fit == :short} if best.nil? || (fit == :full && (best[2] || elements.size > best[1].size))
        end
      end
      best
    end

    # :full when `elements` read at `at`, :short when their words do and the
    # step ends before a value, nil when a word differs.
    private def self.fits(elements : Array(String | Slot), tokens : Array(Token), at : Int32) : Symbol?
      elements.each_with_index do |element, k|
        token = tokens[at + k]?
        unless token
          return element.is_a?(Slot) && k > 0 ? :short : nil
        end
        next if element.is_a?(Slot)
        return nil unless word?(token, element)
      end
      :full
    end

    private def self.word?(token : Token, word : String) : Bool
      token.kind.word? && token.text.compare(word, case_insensitive: true) == 0
    end

    # A filter's name, as its marks say it: its words before its first
    # value, without `with` or `and` ("status", "not in", "matching").
    private def self.name(elements : Array(String | Slot)) : String
      elements.take_while(&.is_a?(String)).map(&.as(String)).reject { |w| {"with", "and", "without"}.includes?(w) }.join(' ')
    end

    # "with status needs a value, as with status "open"."
    private def self.needs_value(elements : Array(String | Slot)) : String
      head = elements.take_while(&.is_a?(String)).map(&.as(String)).join(' ')
      example = EXAMPLES[name(elements).split.first]? || %("...")
      "#{head} needs a value, as #{head} #{example}."
    end

    # "color is no filter of Tasks of; its filters are with status, with
    # project, not in, matching." The word named is the one after `with`
    # when the step wrote `with`, else the word where a filter belongs.
    private def self.unknown(sig : Signature, tokens : Array(Token), at : Int32) : {String, Int32, Int32}
      word = {"with", "and", "without"}.any? { |w| word?(tokens[at], w) } && tokens[at + 1]? ? at + 1 : at
      list = sig.filters.map { |forms| name_with(Pattern.elements(forms[0][0])) }.join(", ")
      {"#{tokens[word].text} is no filter of #{sig.label}; its filters are #{list}.", at, word}
    end

    # A filter's first words as a person writes them first: "with status",
    # "not in", "matching".
    private def self.name_with(elements : Array(String | Slot)) : String
      elements.take_while(&.is_a?(String)).map(&.as(String)).join(' ')
    end
  end
end
