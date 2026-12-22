require "http/client"
require "json"
require "openssl/hmac"

# Sends one webhook. A package of its own in the program.
module WebhooksServices
  def self.webhook_http_client(url : String, method : String, body : String, headers : HTTP::Headers) : HTTP::Client::Response
    HTTP::Client.exec(method, url, headers: headers, body: body)
  end

  def self.trigger_webhook(webhook_url : String, webhook_secret : String?, event : String, payload : JSON::Any, now : Time) : {HTTP::Client::Response, String}
    webhook_id = "msg_#{Random::Secure.hex(12)}"
    timestamp = now.to_unix.to_s
    headers = HTTP::Headers{
      "User-Agent"        => "papra-webhook-client",
      "Content-Type"      => "application/json",
      "Webhook-Id"        => webhook_id,
      "Webhook-Timestamp" => timestamp,
    }
    body = {type: event, timestamp: now, data: payload}.to_json
    if webhook_secret
      headers["Webhook-Signature"] = OpenSSL::HMAC.hexdigest(:sha256, webhook_secret, "#{webhook_id}.#{timestamp}.#{body}")
    end
    response = webhook_http_client(url: webhook_url, method: "POST", body: body, headers: headers)
    {response, body}
  end
end
