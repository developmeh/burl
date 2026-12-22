require "json"
require "log"
require "./ssrf_services"
require "./webhooks_repository"
require "./webhooks_services"

record WebhooksConfig, ssrf_protection_enabled : Bool, webhook_url_allowed_hostnames : Set(String)

# What the program does with webhooks.
module WebhooksUsecases
  class SsrfUnsafeUrlError < Exception
  end

  def self.create_webhook(name : String, url : String, secret : String?, organization_id : String, repository : WebhooksRepository, config : WebhooksConfig) : Webhook
    check_webhook_url_is_ssrf_safe(url, config)
    repository.create_organization_webhook(name, url, secret, organization_id)
  end

  def self.trigger_webhooks(repository : WebhooksRepository, organization_id : String, event : String, payloads : Array(JSON::Any), config : WebhooksConfig, now : Time = Time.utc) : Nil
    webhooks = repository.organization_enabled_webhooks_for_event(organization_id, event)
    safe_webhooks = filter_out_ssrf_unsafe_webhooks(webhooks, config)
    safe_webhooks.each do |webhook|
      payloads.each { |payload| trigger_webhook(webhook, repository, event, payload, now) }
    end
  end

  private def self.filter_out_ssrf_unsafe_webhooks(webhooks : Array(Webhook), config : WebhooksConfig) : Array(Webhook)
    return webhooks unless config.ssrf_protection_enabled
    webhooks.select do |webhook|
      safe = SsrfServices.url_ssrf_safe?(webhook.url, config.webhook_url_allowed_hostnames)
      report_non_ssrf_safe_webhook_url(webhook.url) unless safe
      safe
    end
  end

  private def self.trigger_webhook(webhook : Webhook, repository : WebhooksRepository, event : String, payload : JSON::Any, now : Time) : Nil
    response, request_payload = WebhooksServices.trigger_webhook(webhook.url, webhook.secret, event, payload, now)
    repository.save_webhook_delivery(webhook.id, event, request_payload, response.status_code)
  end

  private def self.report_non_ssrf_safe_webhook_url(url : String) : Nil
    Log.warn { "Webhook URL is not SSRF safe: #{UrlsModels.url_hostname(url)}" }
  end

  def self.check_webhook_url_is_ssrf_safe(url : String, config : WebhooksConfig) : Nil
    return unless config.ssrf_protection_enabled
    unless SsrfServices.url_ssrf_safe?(url, config.webhook_url_allowed_hostnames)
      report_non_ssrf_safe_webhook_url(url)
      raise SsrfUnsafeUrlError.new("the webhook's URL is not allowed")
    end
  end
end
