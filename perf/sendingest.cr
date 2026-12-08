# perf/sendingest.cr -- SENDINGEST's measurement (plan 411): where a host's
# 21-30 s goes between the last byte of a whole-file Send and its answer
# (SENDSPEED, 331 MB over localhost, "nothing to do" every time).
#
#   sendingest SRC RUNS
#
# Home is a copy of SRC, so every drain finds nothing to do, as in
# SENDSPEED's runs. Each run times the steps the host takes, in the order
# it takes them, through the import's own methods (this file reopens
# `Burl::Import` to reach them):
#
#   spool        the body written to the spool, 64 KiB at a time
#                (`Host#spool_upload`'s loop)
#   at_rest      `.copy_source_at_rest`: the spool copied to a scratch file
#   checks       `.source_checks!`: identity, the unjudged-file gate, the
#                defensive open and its checks
#   open         `Database.open_reader` on the scratch, read-only
#   read         `.read_file`: the source's rows read for the plan
#   base         the base found (stamped or discovered)
#   apply_total  `Import.apply!(home, spool, from_network: true)` whole, the
#                call the host makes, for reference against the sum

require "../backend/src/burl"
require "../backend/src/burl/cli"

module Burl
  module Import
    def self.sendingest_steps(home : Database, spool : String) : Array({String, Float64})
      steps = [] of {String, Float64}
      time = ->(name : String, work : Proc(Nil)) do
        start = Time.instant
        work.call
        steps << {name, (Time.instant - start).total_seconds}
        nil
      end
      scratch = PrivateTemp.create("burl-sendingest", ".burl")
      opened = nil.as(Database?)
      begin
        time.call("check_file", -> { check_source_file!(home.path, spool); nil })
        time.call("at_rest", -> { copy_source_at_rest(spool, scratch); nil })
        time.call("checks", -> { source_checks!(scratch, true); nil })
        time.call("open", -> { opened = Database.open_reader(scratch, read_only: true); nil })
        source = nil.as(Source?)
        # `.read_file`, step by step, as it runs them.
        home.db.using_connection do |conn|
          opened.not_nil!.db.using_connection do |tconn|
            claims = nil.as(Claims?)
            time.call("read.claims", -> { claims = file_claims(conn, tconn); nil })
            time.call("read.ordinals", -> { refuse_bad_ordinals!(tconn, "main"); nil })
            home_store = Merkle.new(conn)
            their_store = Merkle.new(tconn)
            checked = nil.as(Set(Bytes)?)
            root = claims.not_nil!.theirs_root
            # `.validate_file_objects!`, step by step, as it runs them.
            time.call("validate.closure", -> { checked = their_store.closure(root).reject { |h| home_store.holds?(h) }.to_set; nil })
            time.call("validate.edges", -> do
              checked.not_nil!.each do |h|
                stored = their_store.stored(h) || next
                stored.edges.each { |(_, child)| their_store.holds?(child) || home_store.holds?(child) }
              end
              nil
            end)
            time.call("validate.objects", -> { check_file_objects!(home_store, their_store); nil })
            time.call("validate.twice_named", -> { refuse_file_twice_named!(home_store, their_store, root); nil })
            time.call("adopt.closure_alone", -> { their_store.closure(root).reject { |h| home_store.holds?(h) }; nil })
            time.call("read.adopt", -> { adopt_file!(conn, home_store, their_store, claims.not_nil!.theirs_root, checked.not_nil!); nil })
            time.call("read.rows", -> { source = source_rows(tconn, claims.not_nil!, "main", conn); nil })
          end
        end
        time.call("base", -> do
          s = source.not_nil!
          if copy_id = s.copy_id
            stamped_base(home, spool, s, copy_id)
          else
            s.discovered_base
          end
          nil
        end)
      ensure
        opened.try(&.close)
        discard_scratch(scratch)
      end
      steps
    end
  end
end

def spool(src : String, dst : String) : Nil
  File.open(src, "rb") do |from|
    File.open(dst, "wb") do |to|
      buffer = Bytes.new(64 * 1024)
      while (n = from.read(buffer)) > 0
        to.write(buffer[0, n])
      end
    end
  end
end

src, runs = ARGV[0], (ARGV[1]? || "2").to_i
dir = File.dirname(src)
home_path = File.join(dir, "home.burl")
File.copy(src, home_path)
home = Burl::Database.open(home_path)
puts "source #{(File.size(src) / 1_048_576.0).round(1)} MB; home a copy of it, so the drain finds nothing to do"
begin
  runs.times do |i|
    spool_path = File.join(dir, "spool-#{i}.burl")
    start = Time.instant
    spool(src, spool_path)
    spooled = (Time.instant - start).total_seconds
    steps = Burl::Import.sendingest_steps(home, spool_path)
    start = Time.instant
    result = Burl::Import.apply!(home, spool_path, from_network: true)
    apply_total = (Time.instant - start).total_seconds
    File.delete?(spool_path)
    line = steps.map { |(name, s)| "#{name} #{s.round(2)}" }.join(", ")
    sum = steps.sum(&.[1])
    puts "run #{i + 1}: spool #{spooled.round(2)}, #{line}; steps sum #{sum.round(2)} s; apply! whole #{apply_total.round(2)} s " \
         "(#{result.nothing_to_do ? "nothing to do" : "drained"}), load #{File.read("/proc/loadavg").split.first}"
  end
ensure
  home.close
end
