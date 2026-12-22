require "db"

# A webhook as the database keeps it.
record Webhook, id : String, name : String, url : String, secret : String?, organization_id : String

# Keeps the webhooks of each organization.
class WebhooksRepository
  def initialize(@db : DB::Database)
  end

  def create_organization_webhook(name : String, url : String, secret : String?, organization_id : String) : Webhook
    id = "wbh_#{Random::Secure.hex(12)}"
    @db.exec("INSERT INTO webhooks (id, name, url, secret, organization_id) VALUES (?, ?, ?, ?, ?)",
      id, name, url, secret, organization_id)
    Webhook.new(id, name, url, secret, organization_id)
  end

  def organization_enabled_webhooks_for_event(organization_id : String, event : String) : Array(Webhook)
    rows = @db.query_all(
      "SELECT w.id, w.name, w.url, w.secret, w.organization_id FROM webhooks w " \
      "JOIN webhook_events e ON e.webhook_id = w.id " \
      "WHERE w.organization_id = ? AND w.enabled = 1 AND e.event_name = ?",
      organization_id, event, as: {String, String, String, String?, String})
    rows.map { |row| Webhook.new(*row) }
  end

  def save_webhook_delivery(webhook_id : String, event : String, request_payload : String, response_status : Int32) : Nil
    @db.exec("INSERT INTO webhook_deliveries (webhook_id, event_name, request_payload, response_status) VALUES (?, ?, ?, ?)",
      webhook_id, event, request_payload, response_status)
  end
end
