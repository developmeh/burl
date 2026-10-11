# txt-diff generator: random sequence diagrams, one construct at a time
# (see run.sh beside this file).
#
#   crystal run gen.cr -- <construct> <seed> <count> <dir>
#
# Writes <dir>/<n>.puml for n in 1..count. The same construct, seed and
# count always write the same files. Each diagram is a random base --
# messages between two to four participants, self-messages, labels or
# none, `++`/`--`, notes, a group now and then -- with the construct
# under test mixed in at random places. `constructs` lists the names.
#
# The generator decides nothing about what is valid: a diagram the
# oracle refuses is classified by run.sh, not avoided here.

CONSTRUCTS = %w(base return return-note multicast par2 parallel autonumber edge slash-note note-topbottom stereotype glyph box newpage pragma)

class Gen
  NAMES  = %w(A B C D)
  ARROWS = ["->", "-->", "->>", "<-", "<--", "->x", "-\\", "o->"]
  WORDS  = %w(hi go ok ping reply x long\ label done ask a\ b)
  KINDS  = %w(actor boundary control entity database collections queue)

  getter lines = [] of String
  getter ps : Array(String)

  def initialize(@r : Random, @construct : String)
    @ps = NAMES.first(@r.rand(2..4))
  end

  def pick(a)
    a[@r.rand(a.size)]
  end

  def label : String
    @r.rand(4) == 0 ? "" : " : #{pick(WORDS)}"
  end

  def two : {String, String}
    a = pick(@ps)
    b = @r.rand(5) == 0 ? a : pick(@ps)
    {a, b}
  end

  def message(extra = "") : Nil
    a, b = two
    act = @r.rand(5) == 0 ? pick([" ++", " ++", " --", " --", " **", " !!"]) : ""
    @lines << "#{a} #{pick(ARROWS)} #{b}#{act}#{extra}#{label}"
  end

  def note : Nil
    case @r.rand(4)
    when 0 then @lines << "note left of #{pick(@ps)} : #{pick(WORDS)}"
    when 1 then @lines << "note right of #{pick(@ps)} : #{pick(WORDS)}"
    when 2 then @lines << "note over #{pick(@ps)} : #{pick(WORDS)}"
    else        @lines << "note #{pick(%w(left right))} : #{pick(WORDS)}"
    end
  end

  def base_step : Nil
    case @r.rand(10)
    when 0 then note
    when 1
      @lines << "#{pick(%w(alt loop opt group critical))} #{pick(WORDS)}"
      @r.rand(1..2).times { message }
      @lines << "end"
    else message
    end
  end

  # One line or block of the construct under test.
  def construct_step : Nil
    case @construct
    when "base" then base_step
    when "return"
      a, b = two
      @lines << "#{a} -> #{b} ++#{label}"
      @r.rand(0..2).times { base_step }
      @lines << "return#{@r.rand(3) == 0 ? "" : " #{pick(WORDS)}"}"
    when "return-note"
      case @r.rand(3)
      when 0
        a, b = two
        @lines << "#{a} -> #{b} ++#{label}"
        @lines << "return #{pick(WORDS)}"
      when 1
        @lines << "ref over #{pick(@ps)} : #{pick(WORDS)}"
      else
        @lines << "group #{pick(WORDS)}"
        message
        @lines << (@r.rand(2) == 0 ? "end" : "else #{pick(WORDS)}")
        if @lines.last.starts_with?("else")
          message
          @lines << "end"
        end
      end
      @lines << "note #{pick(%w(left right))} : #{pick(WORDS)}"
    when "multicast"
      a = pick(@ps)
      rest = @ps.reject(a)
      return message if rest.size < 2
      @lines << "#{a} -> #{rest[0]} & #{rest[1..].sample(@r.rand(1..rest.size - 1), @r).join(" & ")}#{label}"
    when "par2"
      @lines << "par2"
      message
      @lines << "else"
      message
      @lines << "end"
    when "parallel"
      if @r.rand(3) == 0
        @lines << "& group #{pick(WORDS)}" if @lines.any?
        message
        @lines << "end"
      else
        message
        a, b = two
        @lines << "& #{a} -> #{b}#{label}"
      end
    when "autonumber"
      # `resume` with no start before it crashes the oracle (and is refused
      # by name), so it only follows a start.
      forms = ["autonumber", "autonumber 10", "autonumber 3 5", "autonumber \"<b>[000]\""]
      forms += ["autonumber stop", "autonumber resume", "autonumber resume 2"] if @lines.any?(&.starts_with?("autonumber"))
      @lines << pick(forms)
      message
    when "edge"
      p = pick(@ps)
      e = pick(["[->", "->]", "<-]", "[<-", "?->", "->?"])
      line = e.starts_with?("[") || e.starts_with?("?") ? "#{e} #{p}" : "#{p} #{e}"
      @lines << "#{line}#{@r.rand(3) == 0 ? " ++" : ""}#{label}"
      if @r.rand(2) == 0
        note
      elsif @r.rand(2) == 0
        @lines << "activate #{p}"
      end
    when "slash-note"
      note
      @lines << "/ note #{pick(%w(left right over))} of #{pick(@ps)} : #{pick(WORDS)}".sub("over of", "over")
    when "note-topbottom"
      # Attached to the event before it, like `note left :` (05 T60).
      message
      @lines << "note #{pick(%w(top bottom))} : #{pick(WORDS)}"
    when "stereotype", "glyph", "box", "pragma"
      base_step
    when "newpage"
      @lines << "newpage#{@r.rand(2) == 0 ? "" : " #{pick(WORDS)}"}"
    end
  end

  def declarations : Nil
    @lines << "!pragma teoz true" if @construct == "pragma" && @r.rand(2) == 0
    boxed = @construct == "box" ? @ps.first(@r.rand(1..@ps.size)) : [] of String
    @lines << "box #{pick(WORDS)}" unless boxed.empty?
    @ps.each_with_index do |p, i|
      kind = @construct == "glyph" && @r.rand(2) == 0 ? pick(KINDS) : "participant"
      st = ""
      if @construct == "stereotype" && @r.rand(2) == 0
        st = pick([" << (C,#ADD1B2) Svc >>", " <<A>><<B>>", " << Svc >>", " <<A>> <<B>>", " <<plain>>"])
      end
      @lines << "#{kind} #{p}#{st}" if kind != "participant" || !st.empty? || @r.rand(2) == 0 || !boxed.empty?
      @lines << "end box" if !boxed.empty? && i == boxed.size - 1
    end
  end

  def build : String
    declarations
    @r.rand(1..3).times { base_step }
    @r.rand(1..3).times do
      construct_step
      @r.rand(0..2).times { base_step }
    end
    "@startuml\n#{@lines.join("\n")}\n@enduml\n"
  end
end

if ARGV[0]? == "constructs"
  puts CONSTRUCTS.join("\n")
  exit 0
end
construct, seed, count, dir = ARGV[0]?, ARGV[1]?, ARGV[2]?, ARGV[3]?
abort "usage: gen.cr <construct> <seed> <count> <dir>; constructs: #{CONSTRUCTS.join(" ")}" unless construct && seed && count && dir
abort "gen.cr: unknown construct #{construct}; constructs: #{CONSTRUCTS.join(" ")}" unless CONSTRUCTS.includes?(construct)
# String#hash is seeded per process, so the construct's own bytes mix it in.
r = Random.new(seed.to_u64 &+ construct.bytes.sum(0_u64, &.to_u64))
Dir.mkdir_p(dir)
(1..count.to_i).each do |n|
  File.write(File.join(dir, "#{n}.puml"), Gen.new(r, construct).build)
end
