class ReservationAccessAuditJob < ApplicationJob
  queue_as :default

  def perform
    return unless DirectoryGroups.enabled?

    calendars = ResourceCalendar.where(id: future_reservations.select(:resource_calendar_id))
    emails = group_emails(calendars)
    return if emails.nil?

    future_reservations.find_each { |block| revoke(block) unless allowed?(block, emails) }
  end

  private

  def future_reservations
    CalendarBlock.active.reservations.where('starts_at > ?', Time.current).includes(:user, :resource_calendar)
  end

  def group_emails(calendars)
    emails = {}
    group_names(calendars).each do |name|
      members = DirectoryGroups.members_of(name)
      return nil if members.nil?

      emails[name] = members.map { |email| email.to_s.downcase }
    end
    emails
  end

  def group_names(calendars)
    calendars.flat_map { |calendar| Array(calendar.trainer_groups) + Array(calendar.user_groups) }.compact_blank.uniq
  end

  def allowed?(block, emails)
    user = block.user
    return false if user.nil?
    return true if user.admin?

    address = user.email.to_s.downcase
    calendar = block.resource_calendar
    return true if Array(calendar.trainer_groups).compact_blank.any? { |name| emails.fetch(name, []).include?(address) }

    required = Array(calendar.user_groups).compact_blank
    return false if required.empty?

    lists = required.map { |name| emails.fetch(name, []) }
    calendar.require_all_user_groups? ? lists.all? { |list| list.include?(address) } : lists.any? { |list| list.include?(address) }
  end

  def revoke(block)
    CalendarBlock.transaction do
      block.update!(status: 'cancelled', cancellation_reason: 'Access revoked', cancelled_by: nil)
      CalendarChangeLog.block(block, nil, 'access_revoked')
    end
    return if block.user&.email.blank?

    CalendarBlockMailer.access_revoked(block).deliver_later
  end
end
