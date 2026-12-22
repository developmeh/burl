require "./webhooks_usecases"

# Sends an organization's webhooks for an event, with the program's own
# repository and settings.
class WebhookTriggerServices
  def initialize(@config : WebhooksConfig, @repository : WebhooksRepository)
  end

  def trigger_webhooks(organization_id : String, event : String, payloads : Array(JSON::Any)) : Nil
    WebhooksUsecases.trigger_webhooks(@repository, organization_id, event, payloads, @config)
  end
end
