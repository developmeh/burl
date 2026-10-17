require "burl-backend/burl"
require "burl-backend/burl/instance"
require "./settings"
require "./trace_install"

module Burl
  module UI
    # A `burl://note/` link refused because a running burl did not answer
    # (#520): Paul's ruling is "trace and log", with no on-screen state.
    #
    # The process doing this is the short-lived one a browser or a file
    # manager started for the link, and it exits straight after -- so the
    # span is emitted through its own exporter and **flushed before
    # exit**, or it would be dropped without a word. There is no
    # persistent log in burl beyond stderr (the state directory holds
    # only the shader-failure logs and crash reports, each for its own
    # purpose), so the log line is stderr, as Paul was told.
    #
    # The span carries no path (ADR-0044): a notebook is named by its
    # lock key, the hash of its device and inode that its handoff socket
    # is already named by.
    module NoteLinkRefusal
      SPAN = "burl.note_link.refused"

      # The recent notebook holding the note is open in a burl that did
      # not answer.
      HOLDER_BUSY = "holder_busy"
      # No recent notebook holds it, and some burl did not answer: it may
      # be holding it in a notebook the recents do not list.
      MAYBE_HELD_BUSY = "maybe_held_busy"

      def self.attributes(note : String, outcome : String,
                          busy : Array(Burl::Instance::BusySocket),
                          notebook_hash : String?) : Burl::OTel::Attributes
        attributes = Burl::OTel::Attributes{
          "burl.note_link.note"          => note,
          "burl.note_link.outcome"       => outcome,
          "burl.note_link.busy_count"    => busy.size.to_i64,
          "burl.note_link.busy_hashes"   => busy.map { |b| b.path_hash.as(Burl::OTel::AttributeValue) },
          "burl.note_link.first_wait_ms" => busy.map { |b| ms(b.waited[0]?) },
          "burl.note_link.retry_wait_ms" => busy.map { |b| ms(b.waited[1]?) },
        }
        attributes["burl.note_link.notebook_hash"] = notebook_hash if notebook_hash
        attributes
      end

      # The span, through whatever tracer is installed. Separate from
      # `.report!` so a spec can collect it without a collector.
      def self.emit(note : String, outcome : String,
                    busy : Array(Burl::Instance::BusySocket), notebook_hash : String?) : Nil
        Burl::Trace.tracer.span(SPAN, attributes(note, outcome, busy, notebook_hash)) { }
      end

      # Trace, log and flush. `notebook` is the recent notebook refused, when
      # there is one; stderr may name it, the span names only its hash.
      def self.report!(url : String, note : String, outcome : String,
                       busy : Array(Burl::Instance::BusySocket), notebook : String?,
                       settings : Settings) : Nil
        STDERR.puts "burl: #{url}"
        if notebook
          STDERR.puts "  #{notebook} is open in a burl that is not answering; try the link again."
        else
          STDERR.puts "  a running burl is not answering and may hold this note; try the link again."
        end
        waits = busy.map { |b| b.waited.map(&.total_milliseconds.round.to_i).join("+") + "ms" }
        STDERR.puts "  (#{busy.size} silent: #{waits.join(", ")})"
        notebook_hash = notebook.try { |n| File.basename(Burl::Instance.socket_path_for(n), ".sock") rescue nil }
        exporter = TraceInstall.install(settings)
        emit(note, outcome, busy, notebook_hash)
        if exporter && !exporter.shutdown
          STDERR.puts "  the span for this refusal could not be flushed to the collector"
        end
      end

      # The refusal for `burl://note/<number>`, a link that names no
      # notebook, once no running burl took it: `MAYBE_HELD_BUSY` when one
      # was found and did not answer, nil when none was found at all.
      #
      # The integer branch used to say "no burl is running to resolve it
      # in" whatever `busy` held, which was false exactly when a burl was
      # running and silent -- the minimized burl of #577, measured by the
      # seat against 240492f8 -- while the stable-id branch, over the
      # same delivery, said "not answering".
      def self.unnamed_outcome(busy : Array(Burl::Instance::BusySocket)) : String?
        MAYBE_HELD_BUSY unless busy.empty?
      end

      private def self.ms(span : Time::Span?) : Burl::OTel::AttributeValue
        (span.try(&.total_milliseconds.round.to_i64) || -1_i64).as(Burl::OTel::AttributeValue)
      end
    end
  end
end
