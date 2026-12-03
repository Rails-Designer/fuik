require "test_helper"

module Fuik
  class CleanupJobTest < ActiveJob::TestCase
    test "performs cleanup with configured defaults" do
      Fuik.configure do |config|
        config.event_retention = 7.days
        config.cleanup_batch_size = 1
        config.cleanup_pause = 0
      end

      stale = create_event(created_at: 8.days.ago)
      fresh = create_event(created_at: 6.days.ago)

      CleanupJob.perform_now

      assert_not WebhookEvent.exists?(stale.id)
      assert WebhookEvent.exists?(fresh.id)
    ensure
      Fuik.event_retention = 30.days
      Fuik.cleanup_batch_size = 1_000
      Fuik.cleanup_pause = 0
    end

    private

    def create_event(created_at:)
      WebhookEvent.create!(
        provider: "cleanup_job_test",
        event_id: "evt_cleanup_job_#{SecureRandom.hex(4)}",
        event_type: "test",
        body: {}.to_json,
        headers: {},
        created_at: created_at
      )
    end
  end
end
