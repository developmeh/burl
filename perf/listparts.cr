# Where the time of a recipe's run goes, part by part (plan 430, note 2897
# unit 1). Built into listdepth with `-Dparts`; it changes no code of burl's:
# each method here runs the one it stands for and times it.
#
# A part's time is its own: what a part inside it takes is taken off. So the
# parts and "everything else" add up to the whole.
module Parts
  REST = "everything else"

  @@stack = [REST]
  @@spent = Hash(String, Time::Span).new(Time::Span.zero)
  @@calls = Hash(String, Int32).new(0)
  @@since : Time::Instant = Time.instant

  def self.start : Nil
    @@spent.clear
    @@calls.clear
    @@since = Time.instant
  end

  private def self.charge : Nil
    now = Time.instant
    @@spent[@@stack.last] += now - @@since
    @@since = now
  end

  def self.time(name : String, &)
    charge
    @@calls[name] += 1
    @@stack << name
    begin
      yield
    ensure
      charge
      @@stack.pop
    end
  end

  # What a write's block does belongs to whoever opened the write, so the
  # write's own part is its beginning and its commit.
  def self.outside(&)
    charge
    @@stack << (@@stack[-2]? || REST)
    begin
      yield
    ensure
      charge
      @@stack.pop
    end
  end

  def self.report(took : Time::Span) : Nil
    charge
    sum = @@spent.values.sum(Time::Span.zero)
    @@spent.to_a.sort_by { |(_, spent)| -spent }.each do |(name, spent)|
      share = (100 * spent.total_seconds / took.total_seconds).round(1)
      puts "    #{name}: #{spent.total_seconds.round(3)} s, #{share}%, #{@@calls[name]} calls"
    end
    puts "    the parts add up to #{sum.total_seconds.round(3)} s of #{took.total_seconds.round(3)} s"
  end
end

module Burl
  class Blocks
    def of(session : DB::Database | DB::Connection, note_id : Int64) : Array(Block)
      Parts.time("read a note's lines") { previous_def }
    end

    def materialise!(session : DB::Database | DB::Connection, note_id : Int64) : Nil
      Parts.time("write the note's whole text") { previous_def }
    end

    private def reconcile_on(conn : DB::Connection, note_id : Int64,
                             lines : Array({String?, String}), resupplied : Array(String)? = nil) : {Array(String), Array(Block)}
      Parts.time("write the lines") { previous_def }
    end
  end

  class Merkle
    def touch!(note_id : Int64?) : String
      Parts.time("hash") { previous_def }
    end
  end

  module NoteLog
    def self.append!(conn : DB::Connection, id : Int64, kind : String,
                     from_parent_id : Int64? = nil, from_sort_key : String? = nil) : Nil
      Parts.time("history") { previous_def }
    end
  end

  module WriteTransaction
    def self.open(session : DB::Database | DB::Connection, log_only : Bool = false, &)
      Parts.time("begin and commit") do
        previous_def(session, log_only) { |conn| Parts.outside { yield conn } }
      end
    end
  end

  class Notes
    def sync_links!(id : Int64, body : String) : Nil
      Parts.time("links") { previous_def }
    end

    private def resync_tables! : Nil
      Parts.time("recipes that name a table") { previous_def }
    end
  end

  module Verbs
    def self.done(notes : Notes, note : Int64, wrote : Enumerable(Int64), data,
                  touched : Enumerable(Int64) = [] of Int64) : Done
      Parts.time("keep what undo needs") { previous_def }
    end
  end

  module Recipe
    # What burl-recipe's own runner does. Each calls `super` and not
    # `previous_def`: that would look its names up from here, where
    # `BurlRecipe::Refused` is not one.
    class Run
      private def arguments(step : Step)
        Parts.time("a step's arguments") { super }
      end

      private def compile_call(step : Step)
        Parts.time("compile a call") { super }
      end

      private def read_leaf(record : Record) : Nil
        Parts.time("a reading step") { super }
      end

      class VerbsHost
        def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
          Parts.time("a step's preview") { previous_def }
        end

        def run(verb : String, args : JSON::Any) : BurlRecipe::Done
          Parts.time("a step's own work") { previous_def }
        end

        def undo(verb : String, undo : JSON::Any) : Nil
          Parts.time("a step's undo") { previous_def }
        end

        def check!(wrote : JSON::Any) : Nil
          Parts.time("is a note as the run left it") { previous_def }
        end
      end
    end
  end
end
