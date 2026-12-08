# Turns query-string parameters into the occurrences a token is allowed to see.
#
# Events stay events. A class linked to equipment is training, which is how
# the equipment page already treats it. Reservations and maintenance are
# calendar blocks, not a category column on events. The response still has
# one flat record per row and one `kind` value.
class OccurrenceQuery
  FULL_VISIBILITY = {
    public: %w[public],
    members: %w[public members]
  }.freeze
  BLOCK_KINDS = %w[reservation maintenance].freeze
  EVENT_KINDS = %w[event training].freeze

  Hit = Struct.new(:record, :kind, :masked, :title_rank, :starts_at, keyword_init: true)

  OCCURRENCE_WORD_SQL = <<~SQL.squish
    events.title ILIKE ?
    OR COALESCE(events.description, '') ILIKE ?
    OR COALESCE(event_occurrences.custom_title, '') ILIKE ?
    OR COALESCE(event_occurrences.custom_description, '') ILIKE ?
    OR COALESCE(resource_calendars.name, '') ILIKE ?
  SQL

  DISPLAY_TITLE_SQL = "COALESCE(NULLIF(event_occurrences.custom_title, ''), events.title)".freeze

  # Reservation notes stay private, so only a maintenance note is searchable.
  BLOCK_WORD_SQL = <<~SQL.squish
    resource_calendars.name ILIKE ?
    OR (calendar_blocks.kind = 'maintenance' AND COALESCE(calendar_blocks.note, '') ILIKE ?)
  SQL

  attr_reader :audience, :now

  delegate :error, to: :@parameters

  def initialize(params, audience:, now: Time.current)
    @parameters = Parameters.parse(params)
    @audience = audience
    @now = now
  end

  def results
    combined = (occurrence_hits + block_hits).sort_by { |hit| sort_key(hit) }
    {
      rows: combined.first(@parameters.limit),
      more: combined.size > @parameters.limit
    }
  end

  private

  def occurrence_hits
    return [] if BLOCK_KINDS.include?(@parameters.kind)

    ids = occurrence_relation.limit(fetch_limit).pluck('event_occurrences.id')
    records = EventOccurrence.where(id: ids).includes(
      :rsvps, :location, event: %i[hosts location resource_calendar]
    ).index_by(&:id)
    ids.filter_map { |id| occurrence_hit(records[id]) }
  end

  def block_hits
    return [] if @parameters.event_ids.present? || EVENT_KINDS.include?(@parameters.kind)

    ids = block_relation.limit(fetch_limit).pluck('calendar_blocks.id')
    records = CalendarBlock.where(id: ids).includes(:user, resource_calendar: :location).index_by(&:id)
    ids.filter_map { |id| block_hit(records[id]) }
  end

  def occurrence_relation
    scope = EventOccurrence.joins(:event).merge(Event.published)
    scope = scope.where(events: { id: @parameters.event_ids }) if @parameters.event_ids.present?
    scope = scope.where(events: { resource_calendar_id: nil }) if @parameters.kind == 'event'
    scope = scope.where.not(events: { resource_calendar_id: nil }) if @parameters.kind == 'training'
    scope = scope.where(events: { resource_calendar_id: @parameters.resource.id }) if @parameters.resource
    scope = apply_window(scope, 'event_occurrences.occurs_at', EventOccurrence::END_TIME_SQL)
    scope = scope.where(events: { visibility: full_visibilities }) if @parameters.words.any?
    scope = apply_occurrence_words(scope) if @parameters.words.any?
    scope.order(Arel.sql(occurrence_order_sql))
  end

  def block_relation
    scope = CalendarBlock.joins(:resource_calendar)
    scope = scope.where(kind: @parameters.kind) if BLOCK_KINDS.include?(@parameters.kind)
    scope = scope.where(resource_calendar_id: @parameters.resource.id) if @parameters.resource
    scope = apply_window(scope, 'calendar_blocks.starts_at', 'calendar_blocks.ends_at')
    scope = scope.where(resource_calendars: { visibility: full_visibilities }) if @parameters.words.any?
    scope = apply_block_words(scope) if @parameters.words.any?
    scope.order(Arel.sql(block_order_sql))
  end

  # With both dates, direction only orders. Otherwise upcoming means not yet
  # ended and past means already ended, using the occurrence's own duration.
  def apply_window(scope, start_column, end_sql)
    scope = scope.where("#{start_column} >= ?", start_bound) if start_bound
    scope = scope.where("#{start_column} <= ?", end_bound) if end_bound
    return scope if start_bound && end_bound

    if @parameters.direction == 'past'
      scope.where("#{end_sql} <= ?", now)
    else
      scope.where("#{end_sql} > ?", now)
    end
  end

  def apply_occurrence_words(scope)
    scope = scope.joins(occurrence_resource_join)
    @parameters.words.each do |word|
      pattern = like_pattern(word)
      scope = scope.where(OCCURRENCE_WORD_SQL, pattern, pattern, pattern, pattern, pattern)
    end
    scope
  end

  def apply_block_words(scope)
    @parameters.words.each do |word|
      pattern = like_pattern(word)
      scope = scope.where(BLOCK_WORD_SQL, pattern, pattern)
    end
    scope
  end

  def occurrence_hit(record)
    return if record.nil?

    event = record.event
    kind = event.resource_calendar_id.present? ? 'training' : 'event'
    Hit.new(record: record, kind: kind, masked: masked?(event.visibility),
            title_rank: title_rank(record.title), starts_at: record.occurs_at)
  end

  def block_hit(record)
    return if record.nil?

    Hit.new(record: record, kind: record.kind, masked: masked?(record.resource_calendar.visibility),
            title_rank: title_rank(record.resource_calendar.name), starts_at: record.starts_at)
  end

  def masked?(visibility)
    full_visibilities.exclude?(visibility)
  end

  def full_visibilities
    FULL_VISIBILITY.fetch(audience)
  end

  def title_rank(text)
    return 0 if @parameters.words.empty?
    return 0 if @parameters.words.all? { |word| text.to_s.downcase.include?(word.downcase) }

    1
  end

  def sort_key(hit)
    time = @parameters.direction == 'past' ? -hit.starts_at.to_i : hit.starts_at.to_i
    [time, hit.title_rank, hit.record.class.name, hit.record.id]
  end

  def occurrence_order_sql
    time = @parameters.direction == 'past' ? 'event_occurrences.occurs_at DESC' : 'event_occurrences.occurs_at ASC'
    [title_rank_sql(DISPLAY_TITLE_SQL), time, 'event_occurrences.id ASC'].compact.join(', ')
  end

  def block_order_sql
    time = @parameters.direction == 'past' ? 'calendar_blocks.starts_at DESC' : 'calendar_blocks.starts_at ASC'
    [title_rank_sql('resource_calendars.name'), time, 'calendar_blocks.id ASC'].compact.join(', ')
  end

  def title_rank_sql(column)
    return if @parameters.words.empty?

    checks = @parameters.words.map { |word| "#{column} ILIKE #{quote_like(word)}" }
    "CASE WHEN #{checks.join(' AND ')} THEN 0 ELSE 1 END"
  end

  def start_bound
    @parameters.start_on&.in_time_zone&.beginning_of_day
  end

  def end_bound
    @parameters.end_on&.in_time_zone&.end_of_day
  end

  def fetch_limit
    @parameters.limit + 1
  end

  def like_pattern(word)
    "%#{ActiveRecord::Base.sanitize_sql_like(word)}%"
  end

  def quote_like(word)
    ActiveRecord::Base.connection.quote(like_pattern(word))
  end

  def occurrence_resource_join
    'LEFT OUTER JOIN resource_calendars ON resource_calendars.id = events.resource_calendar_id'
  end
end
