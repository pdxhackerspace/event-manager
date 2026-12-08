class CalendarBlock < ApplicationRecord
  KINDS = %w[reservation maintenance].freeze
  STATUSES = %w[active cancelled].freeze
  OVERLAP_MESSAGE = 'That time is already taken'.freeze

  belongs_to :resource_calendar
  belongs_to :user, optional: true
  belongs_to :cancelled_by, class_name: 'User', optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validate :ends_after_start
  validate :no_overlap

  scope :active, -> { where(status: 'active') }
  scope :reservations, -> { where(kind: 'reservation') }
  scope :covering, ->(time) { where('starts_at <= ? AND ends_at > ?', time, time) }

  def reservation?
    kind == 'reservation'
  end

  def maintenance?
    kind == 'maintenance'
  end

  def active?
    status == 'active'
  end

  def cancelled?
    status == 'cancelled'
  end

  def underway?(at = Time.current)
    active? && starts_at <= at && ends_at > at
  end

  # The only name a page, feed, or embed may show. A nil viewer is anonymous.
  def display_name_for(viewer)
    return maintenance_label(viewer) if maintenance?
    return 'Reserved' unless name_visible_to?(viewer)

    user&.name.presence || 'Reserved'
  end

  def name_visible_to?(viewer)
    return trainer?(viewer) if maintenance?
    return true if owner?(viewer) || trainer?(viewer)

    name_opted_in?
  end

  # Name an anonymous caller may repeat. Blank unless this booking opted in.
  def shared_name
    return unless name_opted_in?

    user&.name.presence
  end

  def note_for(viewer)
    return if note.blank?
    return note if maintenance?
    return unless owner?(viewer) || trainer?(viewer)

    note
  end

  def covers_slot?(day, minute_of_day, slot_minutes)
    return false if starts_at.blank? || ends_at.blank?

    slot_start = Time.zone.local(day.year, day.month, day.day, minute_of_day / 60, minute_of_day % 60, 0)
    starts_at < slot_start + slot_minutes.minutes && ends_at > slot_start
  end

  def overlapping_active
    return self.class.none if resource_calendar_id.blank? || starts_at.blank? || ends_at.blank?

    scope = self.class.active.where(resource_calendar_id: resource_calendar_id)
    scope = scope.where.not(id: id) if persisted?
    scope.where('starts_at < ? AND ends_at > ?', ends_at, starts_at)
  end

  private

  def maintenance_label(viewer)
    return "Maintenance (#{user.name})" if name_visible_to?(viewer) && user&.name.present?

    'Maintenance'
  end

  def owner?(viewer)
    viewer.present? && user_id.present? && viewer.id == user_id
  end

  def trainer?(viewer)
    viewer.present? && resource_calendar&.trainer?(viewer)
  end

  def name_opted_in?
    return show_name unless show_name.nil?

    user&.show_name_on_reservations? || false
  end

  def ends_after_start
    return if starts_at.blank? || ends_at.blank?
    return if ends_at > starts_at

    errors.add(:ends_at, 'must be after the start time')
  end

  def no_overlap
    return unless active?
    return if overlapping_active.none?

    errors.add(:base, OVERLAP_MESSAGE)
  end
end
