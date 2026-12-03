module Fuik
  class CleanupJob < ApplicationJob
    queue_as :default

    def perform
      Fuik::WebhookEvent.cleanup
    end
  end
end
