require 'rails_helper'

RSpec.describe ReservationAccessAuditJob do
  before { ActiveJob::Base.queue_adapter = :test }

  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], slot_minutes: 30, name: 'Shop Laser') }
  let(:owner) { create(:user, email: 'ada@example.com', directory_groups: ['Members'], name: 'Ada Lovelace') }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0) }
  let!(:reservation) do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour)
  end

  it 'leaves reservations alone when the directory is off' do
    described_class.perform_now
    expect(reservation.reload).to be_active
  end

  it 'cancels a future reservation when the directory no longer lists the owner' do
    directory_lists('Members' => [])

    expect { described_class.perform_now }.to have_enqueued_mail(CalendarBlockMailer, :access_revoked)
    expect(reservation.reload).to be_cancelled
    expect(reservation.cancellation_reason).to eq('Access revoked')
    expect(EventJournal.last.summary).to include('Ada Lovelace')
  end

  it 'keeps the reservation when the owner is still in a user group' do
    directory_lists('Members' => ['Ada@Example.com'])
    described_class.perform_now
    expect(reservation.reload).to be_active
  end

  it 'keeps a trainer and an admin even when the user groups do not list them' do
    trainer = create(:user, email: 'trainer@example.com', directory_groups: [])
    admin = create(:user, :admin, email: 'admin@example.com')
    trained = create(:resource_calendar, user_groups: ['Members'], trainer_groups: ['Trainers'])
    trainer_block = create(:calendar_block, resource_calendar: trained, user: trainer, starts_at: starts, ends_at: starts + 1.hour)
    admin_block = create(:calendar_block, resource_calendar: calendar, user: admin, starts_at: starts + 2.hours, ends_at: starts + 3.hours)
    directory_lists('Members' => [], 'Trainers' => ['trainer@example.com'])

    described_class.perform_now

    expect(trainer_block.reload).to be_active
    expect(admin_block.reload).to be_active
  end

  it 'cancels when every listed group is required and one is missing' do
    calendar.update!(user_groups: %w[Members Wood], require_all_user_groups: true)
    directory_lists('Members' => ['ada@example.com'], 'Wood' => [])

    described_class.perform_now
    expect(reservation.reload).to be_cancelled
  end

  it 'cancels nobody when a directory lookup fails' do
    other = create(:resource_calendar, user_groups: ['Other'])
    other_block = create(:calendar_block, resource_calendar: other, user: owner, starts_at: starts + 4.hours, ends_at: starts + 5.hours)
    allow(DirectoryGroups).to receive(:enabled?).and_return(true)
    allow(DirectoryGroups).to receive(:members_of) { |name| name == 'Other' ? nil : [] }

    described_class.perform_now

    expect(reservation.reload).to be_active
    expect(other_block.reload).to be_active
  end

  it 'leaves an underway reservation and maintenance in place' do
    underway = create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: 20.minutes.ago, ends_at: 40.minutes.from_now)
    maintenance = create(:calendar_block, resource_calendar: calendar, user: owner, kind: 'maintenance', starts_at: starts + 6.hours, ends_at: starts + 7.hours)
    reservation.update!(status: 'cancelled')
    directory_lists('Members' => [])

    described_class.perform_now

    expect(underway.reload).to be_active
    expect(maintenance.reload).to be_active
  end

  def directory_lists(groups)
    allow(DirectoryGroups).to receive(:enabled?).and_return(true)
    groups.each do |name, emails|
      allow(DirectoryGroups).to receive(:members_of).with(name).and_return(emails)
    end
  end
end
