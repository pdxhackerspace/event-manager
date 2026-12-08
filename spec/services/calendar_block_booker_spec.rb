require 'rails_helper'

RSpec.describe CalendarBlockBooker do
  include ActiveSupport::Testing::TimeHelpers

  before { ActiveJob::Base.queue_adapter = :test }

  let(:calendar) do
    create(:resource_calendar,
           user_groups: ['Members'],
           trainer_groups: ['Trainers'],
           slot_minutes: 30,
           max_duration_minutes: 60,
           max_advance_days: 14,
           max_open_reservations: 1)
  end
  let(:member) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace') }
  let(:trainer) { create(:user, directory_groups: ['Trainers']) }
  let(:start_time) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0, usec: 0) }

  def book(actor, attributes = {})
    described_class.new(calendar: calendar, actor: actor).create({ starts_at: start_time, ends_at: start_time + 1.hour }.merge(attributes))
  end

  it 'books an aligned future reservation for a member' do
    block = book(member, note: 'Cutting acrylic')

    expect(block).to be_persisted
    expect(block.user).to eq(member)
    expect(block.note).to eq('Cutting acrylic')
  end

  it 'refuses a person who is not in a member group' do
    outsider = create(:user, directory_groups: ['Other'])
    block = book(outsider)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:forbidden])
  end

  it 'refuses an archived calendar before it checks the person' do
    calendar.update!(archived_at: Time.current)
    block = book(create(:user, :admin))
    expect(block.errors[:base]).to include(described_class::MESSAGES[:archived])
  end

  it 'refuses an out-of-service calendar' do
    calendar.update!(out_of_service_since: Time.current)
    block = book(member)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:out_of_service])
  end

  it 'refuses a start time that is not in the future' do
    past = 1.hour.ago.in_time_zone.change(min: 0, sec: 0, usec: 0)
    block = book(member, starts_at: past, ends_at: past + 1.hour)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:past])
  end

  it 'refuses a reservation that misses the slot grid' do
    crooked = start_time + 15.minutes
    block = book(member, starts_at: crooked, ends_at: crooked + 1.hour)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:alignment])
  end

  it 'refuses a reservation longer than the calendar allows' do
    block = book(member, ends_at: start_time + 90.minutes)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:duration])
  end

  it 'refuses a reservation further ahead than the calendar allows' do
    distant = 20.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0, usec: 0)
    block = book(member, starts_at: distant, ends_at: distant + 1.hour)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:advance])
  end

  it 'refuses a second open reservation when the member is at the limit' do
    book(member)
    later = start_time + 1.day
    block = book(member, starts_at: later, ends_at: later + 1.hour)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:open_limit])
  end

  it 'lets a trainer ignore the limits and book for someone else' do
    other = create(:user, email: 'grace@example.com')
    book(member)
    block = described_class.new(calendar: calendar, actor: trainer).create(
      starts_at: start_time + 1.day,
      ends_at: start_time + 1.day + 3.hours,
      user_email: 'Grace@Example.com'
    )

    expect(block).to be_persisted
    expect(block.user).to eq(other)
  end

  it 'reports a missing member email' do
    block = described_class.new(calendar: calendar, actor: trainer).create(
      starts_at: start_time, ends_at: start_time + 1.hour, user_email: 'missing@example.com'
    )
    expect(block.errors[:base]).to include(described_class::MESSAGES[:missing_user])
  end

  it 'refuses a time that overlaps an active block' do
    create(:calendar_block, resource_calendar: calendar, starts_at: start_time, ends_at: start_time + 1.hour)
    block = book(member)
    expect(block.errors[:base]).to include(described_class::MESSAGES[:overlap])
  end

  it 'turns a database exclusion error into the overlap message' do
    block = calendar.calendar_blocks.new(kind: 'reservation', status: 'active', user: member, starts_at: start_time, ends_at: start_time + 1.hour)
    error = ActiveRecord::StatementInvalid.new('exclusion')
    allow(error).to receive(:cause).and_return(PG::ExclusionViolation.new('overlap'))
    allow(calendar.calendar_blocks).to receive(:new).and_return(block)
    allow(block).to receive(:save).and_raise(error)

    result = book(member)
    expect(result.errors[:base]).to include(described_class::MESSAGES[:overlap])
  end

  it 'refuses a reservation that overlaps a class on this machine' do
    create(:event, resource_calendar: calendar, start_time: start_time, duration: 60, title: 'Laser class')
    block = book(member)
    expect(block).not_to be_persisted
    expect(block.errors[:base]).to include(described_class::MESSAGES[:blocked])
  end

  it 'refuses a time blocked by an event' do
    blocked = instance_double(ActiveRecord::Relation, exists?: true)
    allow(calendar).to receive(:blocking_occurrences).and_return(blocked)
    block = book(member)
    expect(block).not_to be_persisted
    expect(block.errors[:base]).to include(described_class::MESSAGES[:blocked])
  end

  it 'lets a trainer schedule maintenance that is not on a slot and is longer than the limit' do
    crooked = start_time + 10.minutes
    block = described_class.new(calendar: calendar, actor: trainer).create(
      kind: 'maintenance', starts_at: crooked, ends_at: crooked + 3.hours, note: 'Replacing the belt'
    )

    expect(block).to be_persisted
    expect(block).to be_maintenance
    expect(block.display_name_for(nil)).to eq('Maintenance')
  end

  it 'stores a choice to hide the name on this reservation' do
    member.update!(show_name_on_reservations: true)
    block = book(member, show_name: 'false')
    expect(block.show_name).to be false
    expect(block.display_name_for(nil)).to eq('Reserved')
  end

  it 'asks for confirmation before maintenance cancels a reservation' do
    reservation = book(member)
    maintenance = described_class.new(calendar: calendar, actor: trainer).create(kind: 'maintenance', starts_at: start_time, ends_at: start_time + 1.hour)

    expect(maintenance.errors[:base]).to include(described_class::MESSAGES[:confirm])
    expect(reservation.reload).to be_active
  end

  it 'cancels the reservation and emails the owner when maintenance is confirmed' do
    reservation = book(member)
    maintenance = nil
    expect do
      maintenance = described_class.new(calendar: calendar, actor: trainer).create(
        kind: 'maintenance', starts_at: start_time, ends_at: start_time + 1.hour, confirm_cancel: '1'
      )
    end.to have_enqueued_mail(CalendarBlockMailer, :cancelled_for_maintenance)

    expect(maintenance).to be_persisted
    expect(reservation.reload).to be_cancelled
  end

  it 'keeps the reservation when the maintenance save rolls back' do
    reservation = book(member)
    allow_any_instance_of(CalendarBlock).to receive(:save).and_wrap_original do |original, *args|
      next false if original.receiver.maintenance? && original.receiver.new_record?

      original.call(*args)
    end
    maintenance = described_class.new(calendar: calendar, actor: trainer).create(
      kind: 'maintenance', starts_at: start_time, ends_at: start_time + 1.hour, confirm_cancel: '1'
    )

    expect(maintenance).not_to be_persisted
    expect(reservation.reload).to be_active
  end

  it 'emails the owner when a trainer cancels' do
    reservation = book(member)
    expect do
      described_class.new(calendar: calendar, actor: trainer).cancel(reservation)
    end.to have_enqueued_mail(CalendarBlockMailer, :cancelled_by_staff)
  end

  it 'does not email when the owner cancels' do
    reservation = book(member)
    expect do
      described_class.new(calendar: calendar, actor: member).cancel(reservation)
    end.not_to have_enqueued_mail(CalendarBlockMailer, :cancelled_by_staff)
  end

  it 'refuses maintenance from a member' do
    block = book(member, kind: 'maintenance')
    expect(block.errors[:base]).to include(described_class::MESSAGES[:forbidden])
  end

  describe 'release' do
    it 'ends an underway reservation at the next slot' do
      owner = member
      travel_to(Time.zone.local(2026, 12, 8, 14, 10)) do
        starts = Time.zone.local(2026, 12, 8, 14, 0)
        ends = Time.zone.local(2026, 12, 8, 16, 0)
        block = create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: ends)
        released = described_class.new(calendar: calendar, actor: owner).release(block)
        expect(released.errors).to be_empty
        expect(released.ends_at).to eq(Time.zone.local(2026, 12, 8, 14, 30))
      end
    end

    it 'refuses a release from someone else' do
      block = create(:calendar_block, resource_calendar: calendar, user: member, starts_at: 30.minutes.ago, ends_at: 30.minutes.from_now)
      released = described_class.new(calendar: calendar, actor: trainer).release(block)
      expect(released.errors[:base]).to include(described_class::MESSAGES[:forbidden])
    end
  end
end
