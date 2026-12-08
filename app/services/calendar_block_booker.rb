class CalendarBlockBooker
  MESSAGES = {
    archived: 'This equipment is archived',
    out_of_service: 'This equipment is out of service',
    forbidden: 'You cannot book this equipment',
    missing_user: 'No member has that email',
    unfinished: 'End time must be after the start time',
    past: 'Choose a start time in the future',
    alignment: 'Start and end must line up with a slot',
    duration: 'That reservation is longer than allowed',
    advance: 'That reservation is too far ahead',
    open_limit: 'You already have the maximum number of open reservations',
    overlap: CalendarBlock::OVERLAP_MESSAGE,
    blocked: 'That time is blocked by an event',
    confirm: 'Confirm to cancel the reservations this maintenance replaces',
    not_underway: 'This reservation is not underway',
    last_slot: 'This reservation is already in its last slot'
  }.freeze

  def initialize(calendar:, actor:)
    @calendar = calendar
    @actor = actor
  end

  def create(attributes)
    @confirm = confirmed?(attributes)
    block = build(attributes)
    return MaintenanceReplacement.new(block, actor).call if MaintenanceReplacement.ready?(block, confirm: @confirm) && rejection(block, :create).nil?

    saved = reject_or_save(block, :create)
    CalendarChangeLog.block(saved, actor, 'created')
    saved
  end

  def update(block, attributes)
    staff_edit = staff_change?(block)
    assign_times(block, attributes)
    block.note = attributes[:note].to_s.strip.presence if attributes.key?(:note)
    assign_privacy(block, attributes)
    reject_or_save(block, :update)
    if block.errors.empty?
      MaintenanceReplacement.notify_staff(block) if staff_edit
      CalendarChangeLog.block(block, actor, 'updated')
    end
    block
  end

  def cancel(block, reason: nil)
    unless CalendarBlockPolicy.new(actor, block).cancel?
      block.errors.add(:base, MESSAGES[:forbidden])
      return block
    end

    staff_cancel = staff_change?(block)
    block.status = 'cancelled'
    block.cancelled_by = actor
    block.cancellation_reason = reason.to_s.strip.presence
    saved = block.save
    if saved
      MaintenanceReplacement.notify_staff(block) if staff_cancel
      CalendarChangeLog.block(block, actor, 'cancelled')
    end
    block
  end

  def release(block)
    message = release_problem(block)
    if message
      block.errors.add(:base, message)
      return block
    end

    block.ends_at = rounded_up(Time.current)
    save_block(block)
    CalendarChangeLog.block(block, actor, 'released')
    block
  end

  private

  attr_reader :calendar, :actor

  def reject_or_save(block, action)
    message = rejection(block, action)
    if message
      block.errors.add(:base, message)
      return block
    end

    save_block(block)
    block
  end

  def build(attributes)
    kind = attributes[:kind].to_s == 'maintenance' ? 'maintenance' : 'reservation'
    calendar.calendar_blocks.new(kind: kind, status: 'active', user: resolve_user(attributes, kind)).tap do |block|
      assign_times(block, attributes)
      block.note = attributes[:note].to_s.strip.presence
      assign_privacy(block, attributes)
    end
  end

  def assign_times(block, attributes)
    block.starts_at = parse_time(attributes[:starts_at]) if attributes.key?(:starts_at)
    block.ends_at = parse_time(attributes[:ends_at]) if attributes.key?(:ends_at)
  end

  def assign_privacy(block, attributes)
    return unless block.reservation? && attributes.key?(:show_name)

    block.show_name = case attributes[:show_name].to_s
                      when 'true', '1' then true
                      when 'false', '0' then false
                      end
  end

  def resolve_user(attributes, kind)
    email = attributes[:user_email].to_s.strip
    return actor if email.blank? || !calendar.trainer?(actor)
    return actor if kind == 'maintenance' && email.blank?

    User.find_by(email: email.downcase)
  end

  def rejection(block, action)
    return MESSAGES[:archived] if calendar.archived?
    return MESSAGES[:out_of_service] if calendar.out_of_service?
    return MESSAGES[:missing_user] if block.reservation? && block.user.nil?
    return MESSAGES[:forbidden] unless permitted?(block, action)

    scheduling_problem(block)
  end

  def permitted?(block, action)
    policy = CalendarBlockPolicy.new(actor, block)
    action == :create ? policy.create? : policy.update?
  end

  def scheduling_problem(block)
    return MESSAGES[:unfinished] if block.starts_at.blank? || block.ends_at.blank? || block.ends_at <= block.starts_at
    return MESSAGES[:past] if block.starts_at <= Time.current
    return MESSAGES[:alignment] if block.reservation? && !aligned?(block)

    if block.reservation? && !exempt?
      limited = limit_problem(block)
      return limited if limited
    end
    overlap = MaintenanceReplacement.overlap_message(block, confirm: @confirm)
    return overlap if overlap
    return MESSAGES[:blocked] if calendar.blocking_occurrences(block.starts_at...block.ends_at).exists?

    nil
  end

  def staff_change?(block)
    block.reservation? && block.user.present? && actor != block.user
  end

  def confirmed?(attributes)
    ActiveModel::Type::Boolean.new.cast(attributes[:confirm_cancel])
  end

  def limit_problem(block)
    duration = block.ends_at - block.starts_at
    return MESSAGES[:duration] if calendar.max_duration_minutes && duration > calendar.max_duration_minutes.minutes
    return MESSAGES[:advance] if calendar.max_advance_days && block.starts_at > Time.current + calendar.max_advance_days.days
    return unless calendar.max_open_reservations
    return if open_reservation_count(block) < calendar.max_open_reservations

    MESSAGES[:open_limit]
  end

  def open_reservation_count(block)
    scope = calendar.calendar_blocks.active.reservations.where(user: block.user).where('ends_at > ?', Time.current)
    scope = scope.where.not(id: block.id) if block.persisted?
    scope.count
  end

  def exempt?
    calendar.trainer?(actor)
  end

  def aligned?(block)
    aligned_time?(block.starts_at) && aligned_time?(block.ends_at)
  end

  def aligned_time?(time)
    local = time.in_time_zone
    return false unless local.sec.zero? && local.subsec.zero?

    ((local.hour * 60) + local.min).modulo(calendar.slot_minutes).zero?
  end

  def release_problem(block)
    return MESSAGES[:forbidden] unless block.reservation? && block.active? && block.user == actor
    return MESSAGES[:not_underway] unless block.underway?

    new_end = rounded_up(Time.current)
    return MESSAGES[:last_slot] unless new_end < block.ends_at && new_end > block.starts_at

    nil
  end

  def rounded_up(time)
    local = time.in_time_zone
    minutes = (local.hour * 60) + local.min
    remainder = minutes % calendar.slot_minutes
    extra = local.sec + local.subsec.to_f
    return local.change(sec: 0, usec: 0) if remainder.zero? && extra.zero?

    advance = (calendar.slot_minutes - remainder).minutes - extra.seconds
    (local + advance).change(sec: 0, usec: 0)
  end

  def parse_time(value)
    return if value.blank?
    return value.in_time_zone if value.respond_to?(:in_time_zone) && !value.is_a?(String)

    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end

  def save_block(block)
    block.save
  rescue ActiveRecord::StatementInvalid => e
    raise unless e.cause.is_a?(PG::ExclusionViolation)

    block.errors.add(:base, MESSAGES[:overlap])
    false
  end
end
