# One flat record per occurrence, with the weekday and the relative time
# already written out in the app timezone.
class OccurrenceQuerySerializer
  DESCRIPTION_LIMIT = 500

  def initialize(query, url_helpers:)
    @query = query
    @url_helpers = url_helpers
    @now = query.now
  end

  def as_json(*)
    found = @query.results
    rows = found[:rows].map { |hit| row_for(hit) }
    {
      now: @now.iso8601,
      timezone: Time.zone.name,
      count: rows.size,
      more: found[:more],
      occurrences: rows
    }
  end

  private

  def row_for(hit)
    starts = hit.starts_at
    ends = ends_at(hit.record)
    return masked_row(hit, starts, ends) if hit.masked

    hit.record.is_a?(CalendarBlock) ? block_row(hit, starts, ends) : occurrence_row(hit, starts, ends)
  end

  def occurrence_row(hit, starts, ends)
    occurrence = hit.record
    event = occurrence.event
    {
      id: occurrence.id,
      event_id: event.id,
      title: occurrence.title,
      kind: hit.kind,
      resource: event.resource_calendar&.slug,
      starts_at: starts.iso8601,
      ends_at: ends.iso8601,
      when_text: when_text(starts, ends),
      relative_text: relative_text(starts, ends),
      status: schedule_status(occurrence.status, starts, ends),
      status_text: occurrence_status_text(occurrence),
      location: occurrence.venue_name,
      open_to: event.open_to,
      hosts: event.hosts.filter_map { |host| host.name.presence },
      recurrence_text: recurrence_text(event),
      rsvp: rsvp_json(occurrence),
      description: description_text(occurrence_source(occurrence)),
      url: @url_helpers.event_occurrence_url(occurrence)
    }
  end

  def block_row(hit, starts, ends)
    block = hit.record
    calendar = block.resource_calendar
    name = block.shared_name
    {
      id: block.id,
      event_id: nil,
      title: calendar.name,
      kind: hit.kind,
      resource: calendar.slug,
      starts_at: starts.iso8601,
      ends_at: ends.iso8601,
      when_text: when_text(starts, ends),
      relative_text: relative_text(starts, ends),
      status: schedule_status(block.status, starts, ends),
      status_text: block.cancelled? ? block.cancellation_reason.presence : nil,
      location: calendar.location&.name,
      open_to: nil,
      hosts: name.present? ? [name] : [],
      recurrence_text: nil,
      rsvp: nil,
      description: block.maintenance? ? description_text(block.note) : nil,
      url: @url_helpers.resource_calendar_url(calendar)
    }
  end

  def masked_row(hit, starts, ends)
    record = hit.record
    {
      id: record.id,
      event_id: record.is_a?(EventOccurrence) ? record.event_id : nil,
      title: 'Private Event',
      kind: nil,
      resource: nil,
      starts_at: starts.iso8601,
      ends_at: ends.iso8601,
      when_text: when_text(starts, ends),
      relative_text: relative_text(starts, ends),
      status: schedule_status(record.status, starts, ends),
      status_text: nil,
      location: nil,
      open_to: nil,
      hosts: [],
      recurrence_text: nil,
      rsvp: nil,
      description: nil,
      url: nil
    }
  end

  def ends_at(record)
    return record.ends_at if record.is_a?(CalendarBlock)

    record.occurs_at + record.duration.to_i.minutes
  end

  def schedule_status(status, starts, ends)
    return status if %w[cancelled postponed relocated].include?(status)
    return 'in_progress' if @now >= starts && @now < ends

    'scheduled'
  end

  def occurrence_status_text(occurrence)
    case occurrence.status
    when 'cancelled'
      occurrence.cancellation_reason.presence
    when 'postponed'
      join_text(moved_to(occurrence.postponed_until), occurrence.cancellation_reason)
    when 'relocated'
      place = "Moved to #{occurrence.relocated_to}" if occurrence.relocated_to.present?
      join_text(place, occurrence.cancellation_reason)
    end
  end

  def moved_to(time)
    return if time.blank?

    "Moved to #{time.in_time_zone.strftime('%A, %B %-d, %Y, %-l:%M %p %Z')}"
  end

  def join_text(first, second)
    [first.presence, second.presence].compact.join('. ').presence
  end

  def recurrence_text(event)
    ApplicationController.helpers.schedule_description(event)
  rescue StandardError
    nil
  end

  def rsvp_json(occurrence)
    event = occurrence.event
    required = event.rsvp_enabled? && !occurrence.rsvp_disabled?
    {
      enabled: occurrence.rsvp_open?(@now),
      requirement: required ? 'required' : 'none',
      capacity: required ? occurrence.effective_capacity : nil,
      spots_left: required ? occurrence.spots_remaining : nil
    }
  end

  def occurrence_source(occurrence)
    if occurrence.custom_description_html.present? || occurrence.custom_description.present?
      occurrence.custom_description_html.presence || occurrence.custom_description
    else
      occurrence.event.description_html.presence || occurrence.event.description
    end
  end

  def description_text(source)
    text = HtmlToPlainText.call(source).gsub(/\s+/, ' ').strip
    return if text.blank?

    text.truncate(DESCRIPTION_LIMIT, omission: '')
  end

  def when_text(starts, ends)
    start_local = starts.in_time_zone
    end_local = ends.in_time_zone
    zone = start_local.strftime('%Z')
    starting = start_local.strftime('%A, %B %-d, %Y, %-l:%M %p')
    if start_local.to_date == end_local.to_date
      "#{starting} to #{end_local.strftime('%-l:%M %p')} #{zone}"
    else
      "#{starting} to #{end_local.strftime('%A, %B %-d, %Y, %-l:%M %p')} #{zone}"
    end
  end

  def relative_text(starts, ends)
    return 'happening now' if @now >= starts && @now < ends

    words = ApplicationController.helpers.distance_of_time_in_words(@now, starts)
    starts > @now ? "in #{words}" : "#{words} ago"
  end
end
