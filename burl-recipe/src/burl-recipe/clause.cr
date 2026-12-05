module BurlRecipe
  # A clause from the built-in set a recipe's `Skip if` and `Only if`
  # lines say, and an example's `Expect` line (ADR-0064, section 7 and
  # ruling 5; plan 430, slice RL6). Each clause names a note with a link
  # and says something about it that is true or false when it is checked
  # (`clause_check.cr`):
  #
  # ```
  # [[Inbox]] has 1 open task
  # [[Filed]] has 2 rows
  # [[Journal]] has a child "2026-11-28"
  # line 1 of [[Today]] reads "Buy stamps +home"
  # cell task of row 1 of [[Filed]] reads "Buy stamps"
  # missed
  # ```
  #
  # A bare count means exactly that many, in a condition and in `Expect`
  # alike (Paul, REVIEW 2149 item 2).
  module Clause
    # What a count counts.
    enum Counted
      OpenTasks
      DoneTasks
      Tasks
      Rows
      Children

      # The noun as written for `n` of them: "1 open task", "2 rows".
      def noun(n : Int32) : String
        one = n == 1
        case self
        in OpenTasks then one ? "open task" : "open tasks"
        in DoneTasks then one ? "done task" : "done tasks"
        in Tasks     then one ? "task" : "tasks"
        in Rows      then one ? "row" : "rows"
        in Children  then one ? "child" : "children"
        end
      end
    end

    # How a count compares: a bare number is exact.
    enum Compare
      Exactly
      AtLeast
      AtMost

      def holds?(found : Int32, n : Int32) : Bool
        case self
        in Exactly then found == n
        in AtLeast then found >= n
        in AtMost  then found <= n
        end
      end

      # The expected count as a person writes it: "1", "at least 1".
      def words(n : Int32) : String
        case self
        in Exactly then n.to_s
        in AtLeast then "at least #{n}"
        in AtMost  then "at most #{n}"
        end
      end
    end

    record Count, note : Token, counted : Counted, compare : Compare, n : Int32
    record Child, note : Token, title : String
    record Exists, note : Token
    record Line, note : Token, n : Int32, text : String
    record Cell, note : Token, column : String, row : Int32, text : String
    record Missed

    alias Any = Count | Child | Exists | Line | Cell | Missed

    # The mark on a clause outside the set: every form there is, one per
    # line (Paul, REVIEW 2149 follow-up A: counts with "no", "at least"
    # and "at most", of open, done and all tasks, rows and children, and
    # `exists`).
    def self.help : String
      counted = Counted.values.map(&.noun(2)).join(" / ")
      ["burl cannot read this condition. Write one of these:",
       "[[note]] has N #{counted}",
       "[[note]] exists        [[note]] has a child \"title\"",
       "line N of [[note]] reads \"text\"",
       "cell <column> of row N of [[note]] reads \"text\"",
       "missed      (N may be a number, \"no\", \"at least N\" or \"at most N\")"].join('\n')
    end

    # The clause `tokens` say, or why they say none: the mark's text.
    # `tokens` are the clause alone, after `Skip if`, `Only if` or
    # `Expect`.
    def self.parse(tokens : Array(Token)) : Any | String
      words = tokens.map { |t| t.kind.word? ? t.text.downcase : "" }
      return help if tokens.empty?
      return Missed.new if tokens.size == 1 && words[0] == "missed"
      first = tokens[0]
      if first.kind.link?
        parse_about(first, tokens[1..], words[1..]) || help
      elsif words[0] == "line"
        parse_line(tokens, words) || help
      elsif words[0] == "cell"
        parse_cell(tokens, words) || help
      else
        help
      end
    end

    # `[[note]] exists`, `[[note]] has a child "title"`, `[[note]] has N ...`.
    private def self.parse_about(note : Token, rest : Array(Token), words : Array(String)) : Any?
      return Exists.new(note) if words == ["exists"]
      return nil unless words.first? == "has"
      if words[1, 2]? == ["a", "child"] && rest.size == 4 && rest[3].kind.quoted?
        return Child.new(note, rest[3].text)
      end
      parse_count(note, words[1..])
    end

    private def self.parse_count(note : Token, words : Array(String)) : Count?
      compare, n, rest = count_words(words) || return nil
      counted = counted(rest) || return nil
      Count.new(note, counted, compare, n)
    end

    # The comparison and number a count starts with, and the words after.
    private def self.count_words(words : Array(String)) : {Compare, Int32, Array(String)}?
      case words.first?
      when "no"
        {Compare::Exactly, 0, words[1..]}
      when "at"
        compare = {"least" => Compare::AtLeast, "most" => Compare::AtMost}[words[1]?]? || return nil
        n = words[2]?.try(&.to_i?) || return nil
        return nil if n < 0
        {compare, n, words[3..]}
      else
        n = words.first?.try(&.to_i?) || return nil
        return nil if n < 0
        {Compare::Exactly, n, words[1..]}
      end
    end

    # The counted noun, singular or plural: either reads.
    private def self.counted(words : Array(String)) : Counted?
      case words
      when ["open", "task"], ["open", "tasks"] then Counted::OpenTasks
      when ["done", "task"], ["done", "tasks"] then Counted::DoneTasks
      when ["task"], ["tasks"]                 then Counted::Tasks
      when ["row"], ["rows"]                   then Counted::Rows
      when ["child"], ["children"]             then Counted::Children
      end
    end

    # `line N of [[note]] reads "text"`.
    private def self.parse_line(tokens : Array(Token), words : Array(String)) : Line?
      return nil unless tokens.size == 6 && words[2] == "of" && tokens[3].kind.link? &&
                        words[4] == "reads" && tokens[5].kind.quoted?
      n = words[1].to_i? || return nil
      return nil if n < 1
      Line.new(tokens[3], n, tokens[5].text)
    end

    # `cell <column> of row N of [[note]] reads "text"`; a column whose
    # name has a space is quoted.
    private def self.parse_cell(tokens : Array(Token), words : Array(String)) : Cell?
      return nil unless tokens.size == 9 && words[2] == "of" && words[3] == "row" &&
                        words[5] == "of" && tokens[6].kind.link? && words[7] == "reads" &&
                        tokens[8].kind.quoted?
      column = tokens[1]
      return nil unless column.kind.word? || column.kind.quoted?
      row = words[4].to_i? || return nil
      return nil if row < 1
      Cell.new(tokens[6], column.text, row, tokens[8].text)
    end
  end
end
