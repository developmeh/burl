module Burl
  module Router
    # A browser's sign-ins on the router's notebooks (plan 2583, PF4): the
    # ones waiting for Allow, allowing or rejecting one, the browsers signed
    # in to one notebook, and signing one out.
    class Hosts < Hosting
      # Every sign-in waiting in any served notebook, with its words.
      def sign_in_requests : Array(SignInRequest)
        @entries.flat_map do |name, entry|
          list = entry.host.sign_ins
          next [] of SignInRequest unless list
          list.waiting.map { |each| SignInRequest.new(name, each.id, each.address, each.words, list.seconds_left(each)) }
        end
      end

      # Allows or rejects the waiting sign-in `id`; the notebook it was in.
      def allow_sign_in(id : String) : String
        act_on_sign_in(id, "waiting") { |list| list.allow!(id) }
      end

      def reject_sign_in(id : String) : String
        act_on_sign_in(id, "waiting") { |list| list.reject!(id) }
      end

      # The browsers signed in to notebook `name`.
      def sign_ins(name : String) : Array(SignInRow)
        list = entry!(name, "no browser is signed in to it").host.sign_ins
        return [] of SignInRow unless list
        list.signed_in.map do |each|
          SignInRow.new(each.id, each.address, each.allowed_at.try(&.to_unix) || 0_i64, each.seen_at.try(&.to_unix))
        end
      end

      # Ends the sign-in `id` in notebook `name` at once.
      def sign_out(name : String, id : String) : Bool
        list = entry!(name, "no browser is signed in to it").host.sign_ins
        return false unless list && list.sign_out!(id)
        true
      end

      private def act_on_sign_in(id : String, what : String, & : Serve::SignIns -> Bool) : String
        @entries.each do |name, entry|
          list = entry.host.sign_ins
          next unless list && list.has?(id)
          return name if yield list
        end
        raise Refused.new("no sign-in #{id} is #{what}: it expired, or was answered")
      end
    end
  end
end
