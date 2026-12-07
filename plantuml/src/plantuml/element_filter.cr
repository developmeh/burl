module PlantUML
  # Which elements `remove`/`restore` and `hide`/`show` reach (`CucaDiagram.removed` and
  # `hides2`, each line a `HideOrShow`, a00eddaf): the rules in source order, the last
  # that applies deciding, nothing removed or hidden when none does. One rule for every
  # diagram the jar's `CucaDiagram` draws: formal-spec 14 S31 (class) and 12 S34
  # (component, plan 2290 P1b).
  module ElementFilter
    # One line: what it names, and whether it shows (`show`, `restore`) or not.
    record Rule, what : String, show : Bool

    # An element as the rules see it: the last segment of its qualified name, its
    # stereotype labels, its `$tags`, and whether it is alone and unlinked
    # (`Entity.isAloneAndUnlinked`).
    record Subject, name : String, stereotypes : Array(String), tags : Array(String), unlinked : Bool

    # `HideOrShow.isApplyable`: `$tag` by its tags, `<<s>>` by its stereotypes,
    # `@unlinked` when it is alone and unlinked, any other word by its name; `*` in a
    # pattern matches any run of characters.
    def self.applies?(rule : Rule, s : Subject) : Bool
      w = rule.what
      return s.tags.any? { |t| match?(t, w[1..]) } if w.starts_with?('$')
      return s.stereotypes.any? { |l| match?(l, w[2...-2].strip) } if w.starts_with?("<<") && w.ends_with?(">>")
      return s.unlinked if unlinked?(rule)
      match?(s.name, w)
    end

    def self.unlinked?(rule : Rule) : Bool
      rule.what.compare("@unlinked", case_insensitive: true) == 0
    end

    # Whether the rules leave it removed (or hidden): the last that applies decides.
    def self.filtered?(rules : Array(Rule), s : Subject) : Bool
      rules.reduce(false) { |acc, r| applies?(r, s) ? !r.show : acc }
    end

    # `HideOrShow.match`: equal, or with `*` a whole-name glob.
    private def self.match?(name : String, pattern : String) : Bool
      return name == pattern unless pattern.includes?('*')
      Regex.new("\\A" + pattern.split('*').map { |p| Regex.escape(p) }.join(".*") + "\\z").matches?(name)
    end
  end
end
