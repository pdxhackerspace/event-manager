# Validates the query string for OccurrenceQuery. The first bad parameter
# wins, and the message names it so a caller can correct the next request.
class OccurrenceQuery
  class Parameters
    KINDS = %w[event training maintenance reservation].freeze
    DIRECTIONS = %w[upcoming past].freeze
    DEFAULT_LIMIT = 5
    MAX_LIMIT = 20
    DATE = /\A\d{4}-\d{2}-\d{2}\z/
    EVENT_IDS_ERROR = 'event_ids must be a comma-separated list of event ids'.freeze

    attr_reader :error, :direction, :start_on, :end_on, :words, :kind, :resource, :event_ids, :limit

    def self.parse(params)
      new(params).tap(&:parse)
    end

    def initialize(params)
      @params = params
      @error = nil
    end

    def parse
      @direction = read_direction
      return if error

      @start_on = read_date(:start)
      return if error

      @end_on = read_date(:end)
      return if error

      @words = fetch(:q).split(/\s+/)
      @kind = read_kind
      return if error

      @resource = read_resource
      return if error

      @event_ids = read_event_ids
      return if error

      @limit = read_limit
    end

    private

    def read_direction
      raw = fetch(:direction)
      return 'upcoming' if raw.blank?
      return raw if DIRECTIONS.include?(raw)

      invalid!('direction must be upcoming or past')
    end

    def read_date(key)
      raw = fetch(key)
      return if raw.blank?
      return invalid!("#{key} must be a date (YYYY-MM-DD)") unless DATE.match?(raw)

      Date.iso8601(raw)
    rescue Date::Error
      invalid!("#{key} must be a date (YYYY-MM-DD)")
    end

    def read_kind
      raw = fetch(:kind)
      return if raw.blank?
      return raw if KINDS.include?(raw)

      invalid!('kind must be event, training, maintenance, or reservation')
    end

    def read_resource
      raw = fetch(:resource)
      return if raw.blank?

      ResourceCalendar.find_by(slug: raw) || invalid!('resource must be an equipment slug')
    end

    def read_event_ids
      raw = fetch(:event_ids)
      return if raw.blank?

      parts = raw.split(',').map(&:strip).compact_blank
      return invalid!(EVENT_IDS_ERROR) if parts.empty?
      return invalid!(EVENT_IDS_ERROR) unless parts.all? { |part| part.match?(/\A\d+\z/) }

      parts.map(&:to_i)
    end

    def read_limit
      raw = fetch(:limit)
      return DEFAULT_LIMIT if raw.blank?
      return invalid!('limit must be an integer from 1 to 20') unless raw.match?(/\A[1-9]\d*\z/)

      value = raw.to_i
      return value if value.between?(1, MAX_LIMIT)

      invalid!('limit must be an integer from 1 to 20')
    end

    def fetch(key)
      @params[key].to_s.strip
    end

    def invalid!(message)
      @error = message
      nil
    end
  end
end
