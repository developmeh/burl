require "./gate"

module Burl
  module Serve
    class Host
      # Somebody wants to connect while no code shows: the connection's own
      # address and when it asked (REVIEW 2939). Nothing the asker wrote.
      record CodeAsk, address : String, at : Time

      @code_asked : {CodeAsk, Int32}? = nil

      # The latest request that carried a code, or asked to pair, while no
      # code showed; nil once a code has been shown since.
      def code_asked : CodeAsk?
        held = @code_asked || return nil
        return nil if @gate.showing? || held[1] != @gate.showings
        held[0]
      end

      private def code_asked!(context : HTTP::Server::Context) : Nil
        return if @router || @gate.showing?
        address = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "an unknown address"
        @code_asked = {CodeAsk.new(LogLine.of(address), @gate.clock.call), @gate.showings}
      end
    end
  end
end
