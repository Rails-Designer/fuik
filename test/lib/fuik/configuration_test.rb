require "test_helper"

module Fuik
  class ConfigurationTest < ActiveSupport::TestCase
    test "provides default webhook_processing_job_class" do
      assert_equal "Fuik::WebhookProcessingJob", Fuik.webhook_processing_job_class
    end

    test "configure sets webhook_processing_job_class" do
      Fuik.configure { it.webhook_processing_job_class = "Custom::Job" }

      assert_equal "Custom::Job", Fuik.webhook_processing_job_class
    ensure
      Fuik.webhook_processing_job_class = "Fuik::WebhookProcessingJob"
    end

    test "provides default retention and cleanup settings" do
      assert_equal 30.days, Fuik.event_retention
      assert_equal 1_000, Fuik.cleanup_batch_size
      assert_equal 0, Fuik.cleanup_pause
    end

    test "configure sets retention and cleanup settings" do
      Fuik.configure do |config|
        config.event_retention = 14.days
        config.cleanup_batch_size = 500
        config.cleanup_pause = 0.05
      end

      assert_equal 14.days, Fuik.event_retention
      assert_equal 500, Fuik.cleanup_batch_size
      assert_equal 0.05, Fuik.cleanup_pause
    ensure
      Fuik.event_retention = 30.days
      Fuik.cleanup_batch_size = 1_000
      Fuik.cleanup_pause = 0
    end

    test "dashboard_enabled? defaults to development and test environments" do
      Fuik.configuration.dashboard_enabled = nil

      assert_equal Rails.env.development? || Rails.env.test?, Fuik.configuration.dashboard_enabled?
    end

    test "dashboard_enabled? can be overridden to true" do
      Fuik.configuration.dashboard_enabled = true

      assert Fuik.configuration.dashboard_enabled?
    ensure
      Fuik.configuration.dashboard_enabled = nil
    end

    test "dashboard_enabled? can be overridden to false" do
      Fuik.configuration.dashboard_enabled = false

      refute Fuik.configuration.dashboard_enabled?
    ensure
      Fuik.configuration.dashboard_enabled = nil
    end
  end
end
