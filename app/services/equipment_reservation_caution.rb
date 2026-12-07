# Reservations that overlap an event. Saving the event is never refused;
# the form and the flash only warn.
class EquipmentReservationCaution
  Caution = Data.define(:block, :viewer) do
    def sentence
      start = block.starts_at.in_time_zone
      finish = block.ends_at.in_time_zone
      "#{block.display_name_for(viewer)} on #{block.resource_calendar.name} " \
        "(#{start.strftime('%b %-d, %-I:%M %p')}–#{finish.strftime('%-I:%M %p')})"
    end
  end

  def self.for_event(event, viewer: nil)
    new(ScheduleConflictChecker.windows_for(event), event, viewer).cautions
  end

  def self.for_occurrence(occurrence, viewer: nil)
    start = occurrence.occurs_at
    return [] if start.blank?

    windows = [{ starts_at: start, ends_at: start + occurrence.duration.to_i.minutes }]
    new(windows, occurrence.event, viewer).cautions
  end

  def self.flash_html(view, cautions)
    lines = cautions.map do |caution|
      view.safe_join([
                       caution.sentence,
                       ' ',
                       view.link_to('View the equipment', view.resource_calendar_path(caution.block.resource_calendar), class: 'alert-link')
                     ])
    end
    intro = 'Equipment is already reserved. You can still save this event.'
    view.safe_join([intro, view.tag.br, view.safe_join(lines, view.tag.br)])
  end

  def initialize(windows, event, viewer)
    @windows = windows
    @event = event
    @viewer = viewer
  end

  def cautions
    return [] if @windows.empty?

    overlapping_blocks.map { |block| Caution.new(block, @viewer) }
  end

  private

  def overlapping_blocks
    return CalendarBlock.none if calendar_ids.empty?

    earliest = @windows.min_by { |window| window[:starts_at] }[:starts_at]
    latest = @windows.max_by { |window| window[:ends_at] }[:ends_at]
    CalendarBlock.active.reservations
                 .where(resource_calendar_id: calendar_ids)
                 .where('starts_at < ? AND ends_at > ?', latest, earliest)
                 .includes(:resource_calendar, :user)
                 .select { |block| overlaps_a_window?(block) }
  end

  def overlaps_a_window?(block)
    @windows.any? { |window| block.starts_at < window[:ends_at] && block.ends_at > window[:starts_at] }
  end

  def calendar_ids
    @calendar_ids ||= (linked_ids + location_ids).uniq
  end

  def linked_ids
    return [] if @event.resource_calendar_id.blank?

    ResourceCalendar.where(id: @event.resource_calendar_id, archived_at: nil).ids
  end

  def location_ids
    return [] if @event.location_id.blank?

    scope = ResourceCalendar.where(archived_at: nil, location_id: @event.location_id)
    scope = if @event.busy? || @event.exclusive_approved?
              scope.where.not(location_blocking: 'none')
            else
              scope.where(location_blocking: 'all')
            end
    scope.ids
  end
end
