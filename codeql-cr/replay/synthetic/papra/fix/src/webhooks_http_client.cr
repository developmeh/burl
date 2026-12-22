require "http/client"
require "./block_list_agent"
require "./urls_models"
require "./webhooks_services"

# The client webhooks are sent with: it refuses an address that is not on
# the public internet as it connects, and follows no redirect.
module WebhooksHttpClient
  def self.create_webhook_http_client(ssrf_protection_enabled : Bool, allowed_hostnames : Set(String)) : WebhooksServices::WebhookHttpClient
    ssrf_safe_agent = ssrf_protection_enabled ? BlockListAgent.new : nil

    WebhooksServices::WebhookHttpClient.new do |url, method, body, headers|
      hostname = UrlsModels.url_hostname(url)
      allowlisted = !hostname.nil? && allowed_hostnames.includes?(hostname)
      dispatcher = allowlisted ? nil : ssrf_safe_agent

      if dispatcher
        dispatcher.exec(method, url, headers, body)
      else
        HTTP::Client.exec(method, url, headers: headers, body: body)
      end
    end
  end
end
