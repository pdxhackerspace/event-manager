require 'rails_helper'

RSpec.describe 'Equipment activity journal' do
  include ActiveSupport::Testing::TimeHelpers

  before { ActiveJob::Base.queue_adapter = :test }

  let(:admin) { create(:user, :admin) }
  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], trainer_groups: ['Trainers'], slot_minutes: 30, name: 'Shop Laser') }
  let(:owner) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace') }
  let(:trainer) { create(:user, directory_groups: ['Trainers']) }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0) }

  it 'records a new machine on the admin journal' do
    sign_in admin
    post resource_calendars_path, params: { resource_calendar: { name: 'Band Saw', slot_minutes: 60, visibility: 'public' } }

    expect(EventJournal.last.summary).to eq('Added equipment Band Saw')
    get event_journals_path
    expect(response.body).to include('Band Saw')
  end

  it 'records a trainer cancelling someone else’s reservation' do
    block = create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour)
    sign_in trainer
    post cancel_resource_calendar_calendar_block_path(calendar, block)

    journal = EventJournal.last
    expect(journal.action).to eq('cancelled')
    expect(journal.change_data['for_member']).to eq('Ada Lovelace')
    expect(block.reload).to be_cancelled
  end

  it 'records taking a machine out of service and bringing it back' do
    sign_in trainer
    post out_of_service_resource_calendar_path(calendar), params: { out_of_service_note: 'Belt broke' }
    expect(EventJournal.last.action).to eq('out_of_service')

    post back_in_service_resource_calendar_path(calendar)
    expect(EventJournal.recent_first.first.action).to eq('back_in_service')
  end

  it 'records maintenance that replaces a reservation' do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour)
    sign_in trainer
    post resource_calendar_calendar_blocks_path(calendar), params: {
      calendar_block: {
        kind: 'maintenance',
        starts_at: starts.strftime('%Y-%m-%dT%H:%M'),
        ends_at: (starts + 1.hour).strftime('%Y-%m-%dT%H:%M'),
        confirm_cancel: '1'
      }
    }

    actions = EventJournal.recent_first.limit(2).map(&:action)
    expect(actions).to include('created', 'cancelled')
  end
end
