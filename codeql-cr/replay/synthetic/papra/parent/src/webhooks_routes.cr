require "http/server"
require "json"
require "./webhooks_usecases"

# The API's route that adds a webhook to an organization. Synthetic:
# rewritten from TypeScript, https://github.com/advisories/GHSA-5g86-85rp-f9hx.
# The login, the list of events and the routes that read, change and
# delete a webhook are left out.
class CreateWebhookRoute
  include HTTP::Handler

  def initialize(@repository : WebhooksRepository, @config : WebhooksConfig)
  end

  def call(context : HTTP::Server::Context) : Nil
    organization_id = context.request.path.split('/')[3]
    body = JSON.parse(context.request.body.not_nil!)
    name = body["name"].as_s
    url = body["url"].as_s
    secret = body["secret"]?.try(&.as_s)

    webhook = WebhooksUsecases.create_webhook(name, url, secret, organization_id, @repository, @config)

    context.response.content_type = "application/json"
    {id: webhook.id, name: webhook.name, url: webhook.url}.to_json(context.response)
  end
end
