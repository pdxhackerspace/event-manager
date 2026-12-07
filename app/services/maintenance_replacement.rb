# Cancels reservations that a confirmed maintenance block replaces, then inserts
# the maintenance. A failed save rolls the cancellations back.
class MaintenanceReplacement
  def self.overlap_message(block, confirm:)
    return CalendarBlockBooker::MESSAGES[:overlap] if block.overlapping_active.where.not(kind: 'reservation').exists?
    return if block.overlapping_active.reservations.none?
    return CalendarBlockBooker::MESSAGES[:confirm] if block.maintenance? && !confirm

    CalendarBlockBooker::MESSAGES[:overlap] unless block.maintenance? && confirm
  end

  def self.ready?(block, confirm:)
    block.maintenance? && confirm && block.overlapping_active.reservations.exists?
  end

  def self.notify_staff(block)
    return if block.user&.email.blank?

    CalendarBlockMailer.cancelled_by_staff(block).deliver_later
  end

  def initialize(block, actor)
    @block = block
    @actor = actor
  end

  def call
    replaced = @block.overlapping_active.reservations.includes(:user).to_a
    CalendarBlock.transaction do
      replaced.each { |reservation| cancel(reservation) }
      raise ActiveRecord::Rollback unless @block.save
    end
    finish(replaced)
    @block
  rescue ActiveRecord::StatementInvalid => e
    raise unless e.cause.is_a?(PG::ExclusionViolation)

    @block.errors.add(:base, CalendarBlock::OVERLAP_MESSAGE)
    @block
  end

  private

  def finish(replaced)
    if @block.persisted?
      replaced.each { |reservation| deliver(reservation) }
      CalendarChangeLog.block(@block, @actor, 'created')
    elsif @block.errors.empty?
      @block.errors.add(:base, CalendarBlockBooker::MESSAGES[:overlap])
    end
  end

  def cancel(reservation)
    reservation.update!(status: 'cancelled', cancelled_by: @actor, cancellation_reason: 'Maintenance')
    CalendarChangeLog.block(reservation, @actor, 'cancelled')
  end

  def deliver(reservation)
    return if reservation.user&.email.blank?

    CalendarBlockMailer.cancelled_for_maintenance(reservation).deliver_later
  end
end
