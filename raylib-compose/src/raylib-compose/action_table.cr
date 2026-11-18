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
  #   now unreachable. **It sees only what is registered**: a Hash literal
  #   handed to `#merge!` that names a verb twice has already kept the
  #   second before this table is asked, so a repeat inside one literal is
  #   the literal's to refuse (burl wraps each of its tables in a
  #   compile-time `verb_table` for that).
  # - Looking up a name nothing registered raises `UnknownAction`, which
  #   names it. `UnknownAction` is a `KeyError`, so a caller that rescued
  #   the Hash's error still catches this one.
  #
  # **Every dispatch passes one observer**, set with `#observe`. The
  # wrapper is built once per verb, at registration, but it reads the
  # observer at DISPATCH: so an observer set after the verbs are
  # registered still sees every dispatch, and one set before sees them
  # too. Both orders are correct (the support seat, on #571 slice 6,
  # found this comment saying only the first half, which read as though
  # an observer must exist before registration -- and a reader who
  # believed it would have "fixed" the dispatch-time read and silently
  # killed `BURL_UI_ACTION_LOG`). So a key, a menu entry and a script
  # that name the same verb are seen to reach the same entry, and the
  # observer costs a nil check per dispatch while it is unset.
  class ActionTable
    class DuplicateAction < Exception
    end

    class UnknownAction < KeyError
    end

    # A second `#observe` on one table: see `#observe`.
    class ObserverAlreadySet < Exception
    end

    @observer : Proc(String, Nil)? = nil
    @guard : Proc(String, Proc(Nil), Nil)? = nil

    def initialize
      @table = {} of String => Proc(Nil)
    end

    # Register `action` under `name`, refusing a name already taken.
    def register(name : String, action : Proc(Nil)) : Nil
      if @table.has_key?(name)
        raise DuplicateAction.new("action #{name.inspect} is registered twice; the second would silently replace the first")
      end
      # `@observer` and `@guard` are read here, when the verb is
      # dispatched, not when it is registered -- see the class comment.
      @table[name] = -> {
        @observer.try &.call(name)
        if guard = @guard
          guard.call(name, action)
        else
          action.call
        end
        nil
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
    # runs. It may be set before or after the verbs are registered.
    #
    # **Exactly one observer, and a second `#observe` raises.** It used
    # to replace the first, silently. burl's action log was killed that
    # way twice, and the second time (2026-11-05) the warning in the class
    # comment above was already there. A consumer that wants two things
    # done on every dispatch composes them in its one observer.
    def observe(&observer : String -> Nil) : Nil
      if @observer
        raise ObserverAlreadySet.new("this table already has an observer; compose the second into it rather than replacing it")
      end
      @observer = observer
    end

    # Runs every dispatch in place of calling the verb: handed the verb's
    # name and the verb, it decides whether and how to call it. One guard;
    # setting it replaces the last, and it is read at dispatch like the
    # observer. A consumer uses it to put one rescue around every verb,
    # however the verb was reached, without touching a call site.
    def guard(&guard : String, Proc(Nil) -> Nil) : Nil
      @guard = guard
    end
  end
end
