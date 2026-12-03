require "test_helper"

module Test
  class Test < Fuik::Event
    def process!
      @webhook_event.processed!
    end
  end

  class ProcessingJob < ActiveJob::Base
    cattr_accessor :performed, default: false

    def perform(*)
      self.class.performed = true
    end
  end
end

module Fuik
  class WebhookEventTest < ActiveSupport::TestCase
    test "retry! resets and reprocesses a failed event" do
      event = WebhookEvent.create!(
        provider: "stripe",
        event_id: "evt_retry_1",
        event_type: "checkout.session.completed",
        body: {}.to_json,
        headers: {},
        status: "failed",
        error: "Something went wrong"
      )

      event.retry!

      assert_equal "processed", event.reload.status
      assert_nil event.reload.error
    end

    test "retry! raises for processed events" do
      event = WebhookEvent.create!(
        provider: "stripe",
        event_id: "evt_retry_2",
        event_type: "checkout.session.completed",
        body: {}.to_json,
        headers: {},
        status: "processed"
      )

      assert_raises(RuntimeError, match: /failed/) { event.retry! }
    end

    test "retry! raises for pending events" do
      event = WebhookEvent.create!(
        provider: "stripe",
        event_id: "evt_retry_3",
        event_type: "checkout.session.completed",
        body: {}.to_json,
        headers: {},
        status: "pending"
      )

      assert_raises(RuntimeError, match: /failed/) { event.retry! }
    end

    test "process_later! uses configured job class" do
      original = Fuik.webhook_processing_job_class
      event = WebhookEvent.create!(
        provider: "test",
        event_id: "evt_cfg_1",
        event_type: "test",
        body: {}.to_json,
        headers: {}
      )

      Fuik.configure { it.webhook_processing_job_class = "Test::ProcessingJob" }

      event.process_later!

      assert Test::ProcessingJob.performed
    ensure
      Fuik.webhook_processing_job_class = original
      Test::ProcessingJob.performed = false
    end

    test "cleanup deletes events older than the retention period" do
      stale = create_event(created_at: 31.days.ago)

      assert_equal 1, WebhookEvent.cleanup(retention: 30.days, pause: 0)
      assert_not WebhookEvent.exists?(stale.id)
    end

    test "cleanup keeps events newer than the retention period" do
      fresh = create_event(created_at: 29.days.ago)

      assert_equal 0, WebhookEvent.cleanup(retention: 30.days, pause: 0)
      assert WebhookEvent.exists?(fresh.id)
    end

    test "cleanup keeps an event exactly retention old" do
      boundary = nil

      travel_to Time.utc(2026, 1, 1) do
        boundary = create_event(created_at: Time.current)
      end

      travel_to Time.utc(2026, 1, 31) do
        assert_equal 0, WebhookEvent.cleanup(retention: 30.days, pause: 0)
        assert WebhookEvent.exists?(boundary.id)
      end
    end

    test "cleanup does nothing and returns 0 when retention is nil" do
      stale = create_event(created_at: 100.days.ago)

      assert_equal 0, WebhookEvent.cleanup(retention: nil, pause: 0)
      assert WebhookEvent.exists?(stale.id)
    end

    test "cleanup deletes across multiple batches" do
      5.times { |index| create_event(created_at: 31.days.ago, suffix: "stale_#{index}") }

      assert_equal 5, WebhookEvent.cleanup(retention: 30.days, batch_size: 2, pause: 0)
      assert_equal 0, WebhookEvent.where(created_at: ...30.days.ago).count
    end

    test "cleanup raises for non-positive retention" do
      assert_raises(ArgumentError) { WebhookEvent.cleanup(retention: 0, pause: 0) }
      assert_raises(ArgumentError) { WebhookEvent.cleanup(retention: -1.day, pause: 0) }
    end

    test "cleanup raises for non-positive batch size" do
      assert_raises(ArgumentError) { WebhookEvent.cleanup(retention: 30.days, batch_size: 0, pause: 0) }
    end

    private

    def create_event(created_at:, suffix: SecureRandom.hex(4))
      WebhookEvent.create!(
        provider: "cleanup_test",
        event_id: "evt_cleanup_#{suffix}",
        event_type: "test",
        body: {}.to_json,
        headers: {},
        created_at: created_at
      )
    end
  end
end
