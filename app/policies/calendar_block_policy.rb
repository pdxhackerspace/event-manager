class CalendarBlockPolicy < ApplicationPolicy
  def create?
    return false if user.blank?

    if record.maintenance?
      calendar.trainer?(user)
    else
      calendar.member?(user) && (record.user == user || calendar.trainer?(user))
    end
  end

  def update?
    return false if user.blank? || !record.active?

    if record.maintenance?
      calendar.trainer?(user)
    else
      record.user == user || calendar.trainer?(user)
    end
  end

  def cancel?
    update?
  end

  def release?
    user.present? && record.reservation? && record.active? && record.user == user && record.underway?
  end

  def show_owner_name?
    record.name_visible_to?(user)
  end

  private

  def calendar
    record.resource_calendar
  end
end
