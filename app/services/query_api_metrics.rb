# Counts authenticated event-query requests in one Redis hash so every web
# process shares the number the Prometheus scrape reports.
module QueryApiMetrics
  KEY = 'event_manager:query_api_requests'.freeze

  def self.record(audience)
    Sidekiq.redis { |redis| redis.hincrby(KEY, audience.to_s, 1) }
  rescue StandardError => e
    Rails.logger.warn("QueryApiMetrics: could not record #{audience}: #{e.message}")
  end

  # => { 'public' => '3', 'members' => '1' }
  def self.snapshot
    Sidekiq.redis { |redis| redis.hgetall(KEY) }
  rescue StandardError => e
    Rails.logger.warn("QueryApiMetrics: could not read counters: #{e.message}")
    {}
  end
end
