class ResourceCalendar < ApplicationRecord
  VISIBILITIES = %w[public members].freeze
  LOCATION_BLOCKINGS = %w[none busy_only all].freeze

  belongs_to :location, optional: true
  has_many :calendar_blocks, dependent: :destroy
  has_many :events, dependent: :nullify

  validates :name, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: 200 }
  validates :slug, presence: true, uniqueness: true,
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: 'must be lowercase letters, numbers, and hyphens' }
  validates :visibility, inclusion: { in: VISIBILITIES }
  validates :location_blocking, inclusion: { in: LOCATION_BLOCKINGS }
  validates :slot_minutes, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 1440 }
  validates :max_duration_minutes, :max_advance_days, :max_open_reservations,
            numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :slot_divides_day

  before_validation :prepare_calendar

  scope :visible_index, -> { order(Arel.sql('group_name NULLS LAST'), :name) }

  def self.parse_group_list(value)
    items = value.is_a?(Array) ? value : value.to_s.split(',')
    items.filter_map { |item| item.to_s.strip.presence }.uniq
  end

  def user_groups=(value)
    super(self.class.parse_group_list(value))
  end

  def trainer_groups=(value)
    super(self.class.parse_group_list(value))
  end

  def to_param
    slug
  end

  def members_only?
    visibility == 'members'
  end

  def archived?
    archived_at.present?
  end

  def out_of_service?
    out_of_service_since.present?
  end

  def in_use?
    calendar_blocks.active.covering(Time.current).exists?
  end

  # Active published occurrences that make this equipment unavailable during range.
  # A class linked to the machine always blocks. Other events block only when this
  # calendar says its location is busy, and then only a busy or exclusive event
  # unless every event at the location counts.
  def blocking_occurrences(range)
    return EventOccurrence.none unless range.respond_to?(:begin) && range.begin.present? && range.end.present?

    scope = EventOccurrence.active.joins(:event).merge(Event.active.published)
                           .where('event_occurrences.occurs_at < ?', range.end)
                           .where("#{EventOccurrence::END_TIME_SQL} > ?", range.begin)
                           .includes(:event)
                           .order(:occurs_at)
    scope.where(blocking_sql, *blocking_binds)
  end

  def upcoming_training(limit: 8)
    EventOccurrence.active.joins(:event).merge(Event.active.published)
                   .where(events: { resource_calendar_id: id })
                   .where("#{EventOccurrence::END_TIME_SQL} > ?", Time.current)
                   .includes(:event)
                   .order(:occurs_at)
                   .limit(limit)
  end

  def status_label
    return 'Archived' if archived?
    return 'Out of service' if out_of_service?
    return 'In use' if in_use?

    'Available'
  end

  def status_badge
    return 'secondary' if archived?
    return 'danger' if out_of_service?
    return 'warning' if in_use?

    'success'
  end

  def role_for(user)
    return :viewer if user.nil?
    return :admin if user.admin?

    groups = DirectoryGroups.for(user)
    return :trainer if listed_in?(trainer_groups, groups)
    return :member if member_groups_satisfied?(groups)

    :viewer
  end

  def trainer?(user)
    %i[admin trainer].include?(role_for(user))
  end

  def member?(user)
    %i[admin trainer member].include?(role_for(user))
  end

  def user_groups_text
    Array(user_groups).join(', ')
  end

  def trainer_groups_text
    Array(trainer_groups).join(', ')
  end

  def trainer_emails
    names = Array(trainer_groups).compact_blank
    return if names.empty?

    lists = names.map { |name| DirectoryGroups.members_of(name) }
    return if lists.any?(&:nil?)

    lists.flatten.uniq(&:downcase)
  end

  def slot_count
    1440 / slot_minutes
  end

  def slot_label(index)
    hour, minute = (index * slot_minutes).divmod(60)
    format('%<hour>02d:%<minute>02d', hour:, minute:)
  end

  private

  def blocking_sql
    clauses = ['events.resource_calendar_id = ?']
    clauses << location_blocking_sql if location_id.present? && location_blocking != 'none'
    clauses.join(' OR ')
  end

  def blocking_binds
    binds = [id]
    binds << location_id if location_id.present? && location_blocking != 'none'
    binds
  end

  def location_blocking_sql
    match = 'COALESCE(event_occurrences.location_id, events.location_id) = ?'
    return match if location_blocking == 'all'

    "#{match} AND (events.busy = TRUE OR events.exclusive_status = 'approved')"
  end

  def prepare_calendar
    self.name = name.to_s.strip
    self.group_name = group_name.to_s.strip.presence
    self.slug = slug.to_s.strip.downcase.presence
    generate_slug if slug.blank?
  end

  def generate_slug
    return if name.blank?

    base_slug = name.parameterize
    return if base_slug.blank?

    candidate = base_slug
    counter = 1
    while self.class.where.not(id: id).exists?(slug: candidate)
      candidate = "#{base_slug}-#{counter}"
      counter += 1
    end
    self.slug = candidate
  end

  def slot_divides_day
    return if slot_minutes.blank? || !slot_minutes.is_a?(Integer)
    return if slot_minutes <= 0
    return if (1440 % slot_minutes).zero?

    errors.add(:slot_minutes, 'must divide a day evenly')
  end

  def listed_in?(required, groups)
    names = Array(required).compact_blank
    return false if names.empty?

    names.intersect?(groups)
  end

  def member_groups_satisfied?(groups)
    required = Array(user_groups).compact_blank
    return false if required.empty?

    if require_all_user_groups?
      required.all? { |name| groups.include?(name) }
    else
      required.intersect?(groups)
    end
  end
end
