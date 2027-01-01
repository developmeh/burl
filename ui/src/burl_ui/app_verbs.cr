require "./app"

module Burl
  module UI
    # The in-app call path for burl's verbs (plan 430, slice 0): a
    # `verb:` script step runs any verb in `Burl::Verbs::REGISTRY` with
    # arguments, which no action in the action table can take.
    #
    #     verb:note.retitle:id=12;title=Weekly review;
    #
    # Each `key=value` pair ends with `;`. `BURL_UI_SCRIPT` splits steps on
    # every comma not written `\,` (`ScriptSteps`), so a comma in a value
    # is written `\,`. One written bare arrives cut in two, and the first
    # half then has no closing `;`: the step is refused, naming the verb,
    # rather than run on half a value. Values are read by the
    # parameter's kind: a note is its id.
    #
    # There is no person-facing way in yet: a palette, or a search box,
    # waits for frames (coordinator, 2026-11-18). Slice 3's recipe runner
    # is the next caller.
    #
    # ## Through the gesture where there is one
    #
    # A verb with a gesture runs as that gesture, on the note the step
    # names: note.retitle as the rename field, note.archive as the archive
    # pressed twice. So it folds, refuses quietly and pushes an undo entry
    # exactly as a person's would (coordinator, 2026-11-18, Q3). A verb
    # with no gesture runs its `#call` directly, says a refusal in the
    # footer, and reloads the tree. It has no undo entry, since no verb
    # declares an inverse yet (slice 3), so it clears the undo history as
    # any other write this app did not make does.
    module VerbStep
      PREFIX = "verb:"

      # The verbs that run as a gesture, which `#run_verb_step?` switches
      # on. `verbs_app_spec` fails on a name here the registry does not
      # hold, so a renamed verb cannot quietly fall through to its direct
      # call and lose its undo.
      GESTURED = {"note.retitle", "note.archive"}

      # A malformed step: an unknown verb, an unknown parameter, a key
      # given twice, a pair with no `=`, or pairs with no closing `;`. A scenario's mistake,
      # so it stops the script rather than drawing a frame.
      class Malformed < Exception
      end

      # `step` read into the verb it names and its arguments as JSON.
      def self.parse(step : String) : {Burl::Verbs::VerbForward, JSON::Any}
        name, _, pairs = step[PREFIX.size..].partition(':')
        verb = Burl::Verbs.find(name) ||
               raise Malformed.new("#{step.inspect}: no verb named #{name.inspect}; " \
                                   "verbs: #{Burl::Verbs::REGISTRY.map(&.verb_spec.name).join(", ")}")
        unless pairs.empty? || pairs.ends_with?(';')
          raise Malformed.new("#{step.inspect}: #{name}'s arguments have no closing ';'. " \
                              "BURL_UI_SCRIPT splits steps on commas, so write a comma in a value as \\,")
        end
        seen = Set(String).new
        args = JSON.build do |json|
          json.object do
            pairs.rchop(';').split(';').each do |pair|
              next if pair.empty?
              key, eq, value = pair.partition('=')
              raise Malformed.new("#{step.inspect}: #{pair.inspect} has no '='") if eq.empty?
              param = verb.verb_spec.params.find { |p| p.name == key } ||
                      raise Malformed.new("#{step.inspect}: #{name} takes no #{key.inspect}")
              # A JSON object keeps the last of a repeated key, which would run
              # the verb on one of two values without a word (burl-support).
              raise Malformed.new("#{step.inspect}: #{key} is given twice") unless seen.add?(key)
              write_value(json, key, value, param.kind)
            end
          end
        end
        {verb, JSON.parse(args)}
      end

      private def self.write_value(json : JSON::Builder, key : String, value : String,
                                   kind : Burl::Verbs::Kind) : Nil
        if kind.json_type == "integer"
          # Left as text when it is not a number, so the verb refuses it
          # with its own "must be an integer".
          json.field key, value.to_i64? || value
        else
          json.field key, value
        end
      end
    end

    @[Part("window")]
    class App
      # Runs a `verb:` step, or answers false for any other step.
      private def run_verb_step?(step : String) : Bool
        return false unless step.starts_with?(VerbStep::PREFIX)
        verb, args = VerbStep.parse(step)
        case verb.verb_spec.name
        when "note.retitle" then verb_as_rename!(args)
        when "note.archive" then verb_as_archive!(args)
        else                     verb_direct!(verb, args)
        end
        true
      end

      # note.retitle as the rename gesture: the field opened on the note,
      # holding the new title, committed.
      private def verb_as_rename!(args : JSON::Any) : Nil
        return unless verb_select!(args, "id")
        begin_rename!
        return unless @mode == Mode::Rename
        @rename_field.set(args["title"]?.try(&.as_s?) || "", select_all: false)
        commit_rename!
      end

      # note.archive as the archive gesture: armed, then pressed again.
      private def verb_as_archive!(args : JSON::Any) : Nil
        return unless verb_select!(args, "id")
        disarm_archive!
        archive_selected!
        archive_selected!
      end

      # A verb with no gesture: its own `#call`.
      private def verb_direct!(verb : Burl::Verbs::VerbForward, args : JSON::Any) : Nil
        id = nil
        ran = refusing(verb.verb_spec.name) do
          id = verb.call(@notes, Burl::Verbs::Args.new(args))
        rescue ex : Burl::Verbs::Refused
          say_refusal!(ex.message || "#{verb.verb_spec.name} rejected")
        end
        return unless ran
        @ctl.clear_history! if reload_from_disk!
        id.try { |note_id| @tree.reveal(note_id) }
        @tail_autosaver.edited
      end

      # Selects the note a gesture acts on, as a person would by clicking
      # its row. A step naming no note in the tree is a scenario's
      # mistake, and is refused like one rather than doing nothing.
      private def verb_select!(args : JSON::Any, key : String) : Bool
        id = args[key]?.try(&.as_i64?) ||
             raise VerbStep::Malformed.new("verb: needs #{key}=<note id>")
        unless @tree.items.any? { |item| item.id == id }
          raise VerbStep::Malformed.new("verb: no note #{id} in the tree")
        end
        @tree.reveal(id)
        true
      end
    end
  end
end
