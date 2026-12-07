class CalendarChangeLog
  def self.equipment(calendar, user, action, data = {})
    EventJournal.log_calendar_change(calendar, user, action, data.as_json)
  end

  def self.block(block, user, action)
    return if block.errors.any? || !block.persisted?

    EventJournal.log_calendar_change(block.resource_calendar, user, action, block_data(block, user), block: block)
  end

  def self.block_data(block, user)
    data = {
      'kind' => block.kind,
      'starts_at' => block.starts_at&.iso8601,
      'ends_at' => block.ends_at&.iso8601
    }
    data['for_member'] = block.user.name.presence || block.user.email if block.user && block.user != user
    data
  end
  private_class_method :block_data
end
