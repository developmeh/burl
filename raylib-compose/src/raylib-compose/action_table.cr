module RaylibCompose
  # The table of named, zero-argument verbs a consumer's keys, menus and
  # scripts all dispatch through (#571 slice 6). burl's `App#build_actions`
  # is the hand-populated version 0004 calls "the composition seam that
  # already exists"; this is that table as a kit type, so the rule it
  # already stated as law -- one verb, however it is reached -- is the
  # table's rather than a convention every call site keeps.
  #
  # It is a table and not a registry of objects on purpose: a verb takes
  # no arguments (ADR-0046 keeps that rule), so a name and a proc are the
  # whole of it, and the consumer's call sites keep their shape
  # (`table["name"].call`, `table["name"]?`).
  #
  # **Two things a Hash did silently, this refuses.**
  #
  # - A second registration under a name already taken raises
  #   `DuplicateAction`. With a Hash, `merge!` of two tables that both
  #   define a name keeps the later one, and nothing says the earlier is
  #   now unreachable.
  # - Looking up a name nothing registered raises `UnknownAction`, which
  #   names it. `UnknownAction` is a `KeyError`, so a caller that rescued
  #   the Hash's error still catches this one.
  #
  # **Every dispatch passes one observer**, set with `#observe`: the proc
  # each name resolves to is the registered one wrapped once, at
  # registration, in a call to the observer. So a key, a menu entry and a
  # script that name the same verb are seen to reach the same entry, and
  # the observer costs a nil check per dispatch while it is unset.
  class ActionTable
    class DuplicateAction < Exception
    end

    class UnknownAction < KeyError
    end

    @observer : Proc(String, Nil)? = nil

    def initialize
      @table = {} of String => Proc(Nil)
    end

    # Register `action` under `name`, refusing a name already taken.
    def register(name : String, action : Proc(Nil)) : Nil
      if @table.has_key?(name)
        raise DuplicateAction.new("action #{name.inspect} is registered twice; the second would silently replace the first")
      end
      @table[name] = -> {
        @observer.try &.call(name)
        action.call
      }
    end

    # `#register`, spelled as the Hash assignment the consumer's minted
    # families already use.
    def []=(name : String, action : Proc(Nil)) : Proc(Nil)
      register(name, action)
      action
    end

    # Every entry of a table of verbs, each through `#register`.
    def merge!(actions : Hash(String, Proc(Nil))) : self
      actions.each { |name, action| register(name, action) }
      self
    end

    def [](name : String) : Proc(Nil)
      @table[name]? || raise UnknownAction.new("no action is registered as #{name.inspect}")
    end

    def []?(name : String) : Proc(Nil)?
      @table[name]?
    end

    def has_key?(name : String) : Bool
      @table.has_key?(name)
    end

    def each_key(& : String ->) : Nil
      @table.each_key { |name| yield name }
    end

    def size : Int32
      @table.size
    end

    # Called with each verb's name as it is dispatched, before the verb
    # runs. One observer; setting it replaces the last.
    def observe(&observer : String -> Nil) : Nil
      @observer = observer
    end
  end
end
