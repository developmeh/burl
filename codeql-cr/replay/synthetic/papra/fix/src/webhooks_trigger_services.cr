require "./webhooks_http_client"
require "./webhooks_usecases"

# Sends an organization's webhooks for an event, with the program's own
# repository and settings.
class WebhookTriggerServices
  @http_client : WebhooksServices::WebhookHttpClient

  def initialize(config : WebhooksConfig, @repository : WebhooksRepository)
    @http_client = WebhooksHttpClient.create_webhook_http_client(config.ssrf_protection_enabled, config.webhook_url_allowed_hostnames)
  end

  def trigger_webhooks(organization_id : String, event : String, payloads : Array(JSON::Any)) : Nil
    WebhooksUsecases.trigger_webhooks(@repository, organization_id, event, payloads, @http_client)
  end
end
