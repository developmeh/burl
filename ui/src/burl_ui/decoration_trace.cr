require "burl-backend/burl/trace"
require "burl-backend/burl/shader"
require "./animation_gate"
require "./icon_shaders"
require "./regions"

module Burl
  module UI
    # Decoration's telemetry (plan 186; Paul, 2026-11-18: "since shaders
    # will increase resource usage lets make sure we have telemetry").
    #
    # **One span per 10 s window, and only for a window in which decoration
    # drew.** ADR-0044 §1: "a span per frame is not instrumentation, it is a
    # denial of service against the collector". So frames are counted here,
    # and `burl.ui.decoration` carries the window's totals, backdated to the
    # window's start so its duration is the window. A window with no
    # decoration sends nothing, which before `ShaderFeature::ENABLED` flips
    # is every window.
    #
    # **Measurements, never content (ADR-0044 §3).** An authored shader's
    # name is text a person wrote, the same class as a title or a filename,
    # so it never leaves: such a shader is named by `sha256:` and the first
    # 16 hex of the hash of its source, §3's path rule applied to code. A
    # shipped shader's name is product vocabulary, like a tool name, and is
    # sent as itself. A shipped name with different source is authored. A
    # region is named from the registry (`Regions::PROMISED`), and anything
    # else is sent as "other".
    #
    # Each (shader, region) pair is one span event, at most `MAX_PAIRS` of
    # them, with the rest counted in `dropped_pairs`.
    class DecorationTrace
      WINDOW_S  = 10.0
      MAX_PAIRS =   32

      # The id ADR-0044 §3 allows for a shader: {kind, id}.
      def self.identify(name : String, source : String?) : {String, String}
        if source && IconShaders::LIBRARY.any? { |row| row.name == name && row.source == source }
          {"builtin", name}
        elsif source
          {"authored", "sha256:#{Burl::Shader.content_hash_of(source)[0, 16]}"}
        else
          {"authored", "unknown"}
        end
      end

      def self.region_name(region : String) : String
        Regions::PROMISED.includes?(region) ? region : "other"
      end

      # A compile span's attributes: counts and a boolean, never the log
      # (a GLSL error line can quote source, and a line number beside it
      # would point at the text).
      def self.describe_compile(span : Burl::OTel::Span, name : String, source : String, compiled : Bool) : Nil
        return unless span.recording?
        kind, id = identify(name, source)
        attrs = span.attributes
        attrs["burl.ui.shader.kind"] = kind
        attrs["burl.ui.shader.id"] = id
        attrs["burl.ui.shader.compiled"] = compiled
        attrs["burl.ui.shader.source_bytes"] = source.bytesize.to_i64
      end

      private class Pair
        property draws = 0_i64
        property ms = 0.0
        property animated = false
      end

      @started : Time::Instant? = nil
      @frames = 0_i64
      @redrawn = 0_i64
      @forced = 0_i64
      @draw_ms = 0.0
      @decoration_ms = 0.0
      @pairs = {} of {String, String} => Pair # {shader name, region}

      # `source` answers a shader's source by name, at report time, from
      # the open file's shaders; nil for one it no longer has.
      def initialize(@source : Proc(String, String?), @window_s : Float64 = WINDOW_S)
      end

      # One frame. `draws` is what that frame painted, empty unless it was
      # redrawn. A window that has run `WINDOW_S` is reported first, so the
      # frame that closes it starts the next.
      def observe!(now : Time::Instant, drawn : Bool, forced : Bool, draw_ms : Float64,
                   draws : Array(AnimationGate::Draw)) : Nil
        started = @started ||= now
        if (now - started).total_seconds >= @window_s
          report_decoration_window!(started, now) unless @pairs.empty?
          reset!(now)
        end
        @frames += 1
        @redrawn += 1 if drawn
        @forced += 1 if forced
        @draw_ms += draw_ms if drawn
        draws.each do |draw|
          pair = @pairs[{draw.shader, draw.region}] ||= Pair.new
          pair.draws += 1
          pair.ms += draw.cpu_ms
          pair.animated ||= draw.animated
          @decoration_ms += draw.cpu_ms
        end
      end

      private def reset!(now : Time::Instant) : Nil
        @started = now
        @frames = @redrawn = @forced = 0_i64
        @draw_ms = @decoration_ms = 0.0
        @pairs.clear
      end

      # The span is this method (ADR-0044 §1: at a named method boundary).
      private def report_decoration_window!(started : Time::Instant, now : Time::Instant) : Nil
        Burl::Trace.tracer.span("burl.ui.decoration", started: started) do |span|
          next unless span.recording?
          attrs = span.attributes
          attrs["burl.ui.decoration.window_s"] = (now - started).total_seconds
          attrs["burl.ui.decoration.frames"] = @frames
          attrs["burl.ui.decoration.redrawn"] = @redrawn
          attrs["burl.ui.decoration.forced"] = @forced
          attrs["burl.ui.decoration.draw_ms_total"] = @draw_ms
          attrs["burl.ui.decoration.decoration_ms_total"] = @decoration_ms
          attrs["burl.ui.decoration.dropped_pairs"] = {@pairs.size - MAX_PAIRS, 0}.max.to_i64
          @pairs.to_a.sort_by { |_, pair| -pair.ms }.first(MAX_PAIRS).each do |(name, region), pair|
            kind, id = DecorationTrace.identify(name, @source.call(name))
            event = Burl::OTel::Attributes.new
            event["burl.ui.shader.kind"] = kind
            event["burl.ui.shader.id"] = id
            event["burl.ui.decoration.region"] = DecorationTrace.region_name(region)
            event["burl.ui.decoration.draws"] = pair.draws
            event["burl.ui.decoration.ms_total"] = pair.ms
            event["burl.ui.decoration.animated"] = pair.animated
            span.add_event("burl.ui.decoration.pair", event)
          end
        end
      end
    end
  end
end
