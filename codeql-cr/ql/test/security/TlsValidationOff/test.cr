# Fixture for TlsValidationOffAlert. Nothing here runs: it is read as text.
class Dialer
  @kept : OpenSSL::SSL::Context::Client?
  property shared : OpenSSL::SSL::Context::Client

  def reported(given : OpenSSL::SSL::Context::Client | Nil)
    given.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    @kept.verify_mode = :none
    @shared.verify_mode = :none
    HTTP::Client.new("a.example.com", tls: OpenSSL::SSL::Context::Client.insecure)
    settings = {"verify_mode" => "NONE"}
    from = OpenSSL::SSL::Context::Client.from_hash(settings)
    from
  end

  def reported_when_given_back
    context = OpenSSL::SSL::Context::Client.new
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    context
  end

  def passed_over(flag, unknown, server : OpenSSL::SSL::Context::Server)
    unknown.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    server.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    picked = OpenSSL::SSL::Context::Client.new
    picked.verify_mode = flag ? OpenSSL::SSL::VerifyMode::NONE : OpenSSL::SSL::VerifyMode::PEER
    HTTP::Client.new("a.example.com", tls: picked)
    again = OpenSSL::SSL::Context::Client.new
    again.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    again.verify_mode = OpenSSL::SSL::VerifyMode::PEER
    HTTP::Client.new("a.example.com", tls: again)
  end

  def passed_over_idle
    idle = OpenSSL::SSL::Context::Client.insecure
    idle.add_options(OpenSSL::SSL::Options::ALL)
    tapped = OpenSSL::SSL::Context::Client.new.tap { |c| c.verify_mode = :none }
    HTTP::Client.new("a.example.com", tls: true)
  end
end

class OtherDialer
  def passed_over_another_class
    @kept.verify_mode = :none
  end
end

class TappedDialer
  def reported_after_a_tap
    context = OpenSSL::SSL::Context::Client.new.tap { |c| c.add_options(OpenSSL::SSL::Options::ALL) }
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    context
  end
end
