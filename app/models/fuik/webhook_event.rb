# frozen_string_literal: true

module Fuik
  class WebhookEvent < ApplicationRecord
    self.table_name = "fuik_webhook_events"

    # Delete events older than the retention period in bounded batches.
    #
    # @param retention [ActiveSupport::Duration, nil] nil disables cleanup
    # @param batch_size [Integer] rows deleted per transaction
    # @param pause [Numeric] seconds to sleep between batches
    # @return [Integer] total rows deleted
    def self.cleanup(retention: Fuik.event_retention, batch_size: Fuik.cleanup_batch_size, pause: Fuik.cleanup_pause)
      return 0 if retention.nil?

      raise ArgumentError, "retention must be a positive duration" if retention.to_i < 1
      raise ArgumentError, "batch_size must be positive" if batch_size.to_i < 1

      retention_cutoff = retention.ago
      deleted_count = 0

      loop do
        deleted_in_batch = where(created_at: ...retention_cutoff).limit(batch_size).delete_all
        deleted_count += deleted_in_batch
        break deleted_count if deleted_in_batch.zero?

        sleep(pause) if pause.positive?
      end
    end

    def self.event_class_for(provider, event_type)
      "#{provider.camelize}::#{event_type.tr("./:-[]", "_").camelize}".safe_constantize
    end

    include Filterable

    enum :status, %w[pending processed failed].index_by(&:itself), default: "pending"

    validates :provider, presence: true
    validates :event_id, presence: true

    def payload
      @payload ||= JSON.parse(body)
    rescue JSON::ParserError
      {}
    end

    # Mark the event as successfully processed.
    #
    # @return [Boolean] true if the update succeeded
    def processed!
      update!(status: "processed")
    end

    # Mark the event as failed and record the error.
    #
    # @param error [String, nil] optional error message or object
    #
    # @return [Boolean] true if the update succeeded
    def failed!(error = nil)
      update!(status: "failed", error: error.to_s)
    end

    # Retry a failed event. Resets its status back to pending, clears the error,
    # and enqueues processing via WebhookProcessingJob.
    #
    # @raise [RuntimeError] if the event is not in a failed state
    #
    # @return [Boolean] true if the update succeeded
    def retry!
      raise "Can only retry failed events" unless failed?

      update!(status: "pending", error: nil)
      process_later!
    end

    def process_later!
      event_class = self.class.event_class_for(provider, event_type)

      Fuik.webhook_processing_job_class.constantize.perform_later(event_class.name, self) if event_class
    end
  end
end
