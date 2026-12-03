# Fuik

**A fish trap for webhooks**

Fuik (Dutch for fish trap) is a Rails engine that catches and stores webhooks from any provider. View all events in the admin interface, then create event classes to add your business logic.

<img alt="Fuik admin interface" src="https://raw.githubusercontent.com/Rails-Designer/fuik/HEAD/.github/docs/webhooks-index.jpg" style="max-width: 100%;">

**Sponsored By [Rails Designer](https://railsdesigner.com/)**

<a href="https://railsdesigner.com/" target="_blank">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Rails-Designer/fuik/HEAD/.github/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/Rails-Designer/fuik/HEAD/.github/logo-light.svg">
    <img alt="Rails Designer" src="https://raw.githubusercontent.com/Rails-Designer/fuik/HEAD/.github/logo-light.svg" width="240" style="max-width: 100%;">
  </picture>
</a>


## Quick start

```bash
# Install
bundle add fuik
bin/rails generate fuik:install
bin/rails db:migrate

# Point your webhook to
POST https://yourdomain.com/webhooks/stripe
```

That's it. Webhooks are captured and visible at `/webhooks`.


## Installation

Add to your Gemfile:
```ruby
gem "fuik"
```

Then run:
```bash
bundle install
bin/rails generate fuik:install
bin/rails db:migrate
```

The engine mounts at `/webhooks` automatically.


## Usage

### View events

Visit `/webhooks` to see all received webhooks. Click any event to view all the payload details and copy the payload or download as JSON.

<img alt="Fuik event detail interface" src="https://raw.githubusercontent.com/Rails-Designer/fuik/HEAD/.github/docs/event-detail.jpg" style="max-width: 100%;">

> [!IMPORTANT]
> The dashboard is enabled in development and test only (not authenticated). For production, set `Fuik.configuration.dashboard_enabled = true` and point `Fuik.configuration.events_controller_parent` to a controller that requires authentication.


### Dashboard features

* **Copy payload as JSON**: click a button, payload is in your clipboard
* **Download payload as JSON file**: keep it for testing, debugging or throw it at your LLM agent, bot or colleague
* **Add `.json` to any URL**: get the raw payload without the UI
* **`GET /events.json`**: index as JSON with filter support
* **Click any key to get the Ruby accessor path**: click any key and get, e.g. `payload["line_items"][0]["product_id"]` (say what? 🤯)



### Add business logic

Generate classes for events you want to process:
```bash
bin/rails generate fuik:provider stripe checkout_session_completed
```

This creates:
- `app/webhooks/stripe/base.rb`
- `app/webhooks/stripe/checkout_session_completed.rb`

Each class is a thin wrapper around your business logic:
```ruby
module Stripe
  class CheckoutSessionCompleted < Base
    def process!
      User.find_by(id: payload.client_reference_id).tap do |user|
        user.activate_subscription!
        user.send_welcome_email

        # etc.
      end

      @webhook_event.processed!
    end
  end
end
```

The `payload` method supports dot notation and standard hash methods:
```ruby
# Dot notation
payload.client_reference_id
payload.customer.email

# Hash syntax (strings/symbols)
payload["client_reference_id"]
payload[:customer_id]
```

Implement `Base.verify!` to enable signature verification:
```ruby
module Stripe
  class Base < Fuik::Event
    def self.verify!(request)
      secret = Rails.application.credentials.dig(:stripe, :signing_secret)
      signature = request.headers["Stripe-Signature"]

      Stripe::Webhook.construct_event(
        request.raw_post,
        signature,
        secret
      )
    rescue Stripe::SignatureVerificationError => error
      raise Fuik::InvalidSignature, error.message
    end
  end
end
```

If `Provider::Base.verify!` exists, Fuik calls it automatically. Invalid signatures return 401 without storing the webhook.


### Configuration

Configure Fuik in `config/initializers/fuik.rb`:
```ruby
Fuik.configure do |config|
  # config.events_controller_parent = "AdministrationController"
  # config.providers_allowed = %w[stripe github postmark]
  # config.dashboard_enabled = Rails.env.development? || Rails.env.test?

  # config.event_retention = 30.days  # nil keeps events forever
  # config.cleanup_batch_size = 1_000
  # config.cleanup_pause = 0  # seconds between batches
end
```


### Retention

Fuik does not run cleanup after itself automatically. Have your scheduler of choice run `Fuik::CleanupJob`, or call `Fuik::WebhookEvent.cleanup` directly from cron:

```bash
bin/rails runner 'Fuik::WebhookEvent.cleanup'
```

Without this, events are kept indefinitely. `config.event_retention` defaults to `30.days`; set it to `nil` to keep events forever even when cleanup runs.

Cleanup deletes in batches (`config.cleanup_batch_size`, default `1_000`) so large tables are pruned in short transactions with progress kept after an interruption. `config.cleanup_pause` (default `0`) sleeps between batches; use `0.05`–`0.1` on SQLite to let other writers acquire the lock.


### Custom job class

Webhook events are processed asynchronously by `Fuik::WebhookProcessingJob`. When processing raises, the event is marked as `failed` so you can retry it from the dashboard.

Define a custom job class, then configure Fuik to use it:
```ruby
# app/jobs/webhook_processing_job.rb
class WebhookProcessingJob < ApplicationJob
  queue_as :webhooks

  retry_on MyApp::WebhookError, attempts: 5
  discard_on ActiveJob::DeserializationError

  def perform(event_class_name, webhook_event)
    event_class_name.safe_constantize.new(webhook_event).process!
  end
end
```

```ruby
# config/initializers/fuik.rb
Fuik.configure do |config|
  config.webhook_processing_job_class = "WebhookProcessingJob"
end
```

The `perform` method receives two arguments:
- `event_class_name`: a string like `"Stripe::CheckoutSessionCompleted"` that resolves to your event class
- `webhook_event`: the `Fuik::WebhookEvent` record with the payload, headers and status


### Testing event classes

Unit test your `process!` methods without a database using the built-in test helper:
```ruby
# test/test_helper.rb
require "fuik/test_helpers"

class ActiveSupport::TestCase
  include Fuik::TestHelpers
end
```

```ruby
# test/webhooks/stripe/checkout_session_completed_test.rb
module Stripe
  class CheckoutSessionCompletedTest < ActiveSupport::TestCase
    test "processes a completed checkout" do
      event = build_webhook_event(
        provider: "stripe",
        event_type: "checkout.session.completed",
        payload: { "client_reference_id" => "user_123" }
      )

      CheckoutSessionCompleted.new(event).process!

      assert_equal "processed", event.status
    end

    test "fails when customer is not found" do
      event = build_webhook_event(
        provider: "stripe",
        event_type: "checkout.session.completed",
        payload: {}
      )

      CheckoutSessionCompleted.new(event).process!

      assert_equal "failed", event.status
      assert_equal "Customer not found", event.error
    end
  end
end
```

Your `process!` calls `@webhook_event.processed!` on success and `@webhook_event.failed!(error)` on failure:
```ruby
module Stripe
  class CheckoutSessionCompleted < Base
    def process!
      user = User.find_by(id: payload.client_reference_id)

      if user.present?
        user.activate_subscription!

        @webhook_event.processed!
      else
        @webhook_event.failed!("Customer not found")
      end
    end
  end
end
```


### Provider allowlist

By default all providers are accepted, in every environment. Tighten with `Fuik.configuration.providers_allowed`:
```ruby
# Explicit allowlist
Fuik.configuration.providers_allowed = %w[stripe github postmark]
```

Providers not in the allowlist return `404 Not Found`.


### Event type & ID lookup

Fuik automatically extracts event types and IDs from common locations:

**Event Type:**
1. provider Base class (if configured);
2. common headers (`X-Github-Event`, `X-Event-Type`, etc.);
3. payload (`type`, `event`, `event_type`);
4. falls back to `"unknown"`.

**Event ID:**
1. provider Base class (if configured);
2. common headers (`X-GitHub-Delivery`, `X-Event-Id`, etc.);
3. payload (`id`).
4. falls back to MD5 hash of request body.


#### Custom lookup

Define `event_type` and/or `event_id` on your provider's Base class if Fuik can't find them on its own:
```ruby
module CustomProvider
  class Base < Fuik::Event
    event_type header: "X-Custom-Event"
    event_id header: "X-Custom-Id"
  end
end
```

You can also read from the payload body or use a static value:
```ruby
event_type payload: "event_type"  # payload["event_type"]
event_type payload: "data.type"  # nested via dot-notation (payload["data"]["type"])
event_type "always_this_value"  # static/literal

event_id payload: "id"
```


### Pre-packaged providers

Fuik includes ready-to-use [templates for common providers](https://github.com/Rails-Designer/fuik/tree/main/lib/generators/fuik/provider/templates).


## Monitoring

Fuik publishes lifecycle events via `ActiveSupport::Notifications`. Subscribe to track webhook activity:
```ruby
ActiveSupport::Notifications.subscribe("webhook_received.fuik") do |event|
  Rails.logger.info("[Fuik] Received #{event.payload[:provider]}:#{event.payload[:event_type]}")
end
```

Available events:

| Event | When it fires |
|---|---|
| `webhook_received.fuik` | Event record created |
| `webhook_processed.fuik` | `process!` completed |
| `webhook_failed.fuik` | `process!` raised |
| `webhook_signature_invalid.fuik` | Signature verification failed (401) |
| `webhook_receive_error.fuik` | Unexpected error during receive (500) |


## Add your custom provider

Have a provider template others could use? Add it to [lib/generators/fuik/provider/templates/your_provider/](https://github.com/Rails-Designer/fuik/tree/main/lib/generators/fuik/provider/templates) and submit a PR!

Include:
- `base.rb.tt` with signature verification (if applicable);
- event class templates with helpful TODO comments.


## Contributing

This project uses [Standard](https://github.com/testdouble/standard) for formatting Ruby code. Please make sure to run `rake` before submitting pull requests.


## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
