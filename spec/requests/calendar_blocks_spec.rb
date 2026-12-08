require 'rails_helper'

RSpec.describe 'Equipment bookings' do
  include ActiveSupport::Testing::TimeHelpers

  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], slot_minutes: 30, name: 'Public Laser') }
  let(:member) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace') }
  let(:start_time) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0, usec: 0) }

  def booking_params(starts_at, ends_at)
    {
      calendar_block: {
        starts_at: starts_at.strftime('%Y-%m-%dT%H:%M'),
        ends_at: ends_at.strftime('%Y-%m-%dT%H:%M'),
        note: 'Project night'
      }
    }
  end

  it 'lets a member reserve a slot and shows it on the calendar' do
    sign_in member
    expect do
      post resource_calendar_calendar_blocks_path(calendar), params: booking_params(start_time, start_time + 1.hour)
    end.to change(CalendarBlock, :count).by(1)

    get resource_calendar_path(calendar, week: start_time.to_date)
    expect(response.body).to include('Ada Lovelace</span>')
    expect(response.body).not_to include('Project night')
  end

  it 'shows the overlap error and does not create a second block' do
    sign_in member
    post resource_calendar_calendar_blocks_path(calendar), params: booking_params(start_time, start_time + 1.hour)

    expect do
      post resource_calendar_calendar_blocks_path(calendar), params: booking_params(start_time, start_time + 1.hour)
    end.not_to change(CalendarBlock, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('That time is already taken')
  end

  it 'refuses a visitor' do
    post resource_calendar_calendar_blocks_path(calendar), params: booking_params(start_time, start_time + 1.hour)
    expect(response).to redirect_to(new_user_session_path)
  end

  it 'lets the owner cancel' do
    block = create(:calendar_block, resource_calendar: calendar, user: member, starts_at: start_time, ends_at: start_time + 1.hour)
    sign_in member

    post cancel_resource_calendar_calendar_block_path(calendar, block)

    expect(block.reload).to be_cancelled
    expect(response).to redirect_to(resource_calendar_path(calendar))
  end

  it 'lets the owner release the rest of an underway reservation' do
    sign_in member
    travel_to(Time.zone.local(2026, 12, 8, 14, 10)) do
      starts = Time.zone.local(2026, 12, 8, 14, 0)
      ends = Time.zone.local(2026, 12, 8, 16, 0)
      block = create(:calendar_block, resource_calendar: calendar, user: member, starts_at: starts, ends_at: ends)
      post release_resource_calendar_calendar_block_path(calendar, block)
      expect(block.reload.ends_at).to eq(Time.zone.local(2026, 12, 8, 14, 30))
    end
  end

  it 'shows an in-use calendar on the equipment list' do
    create(:calendar_block, resource_calendar: calendar, starts_at: 20.minutes.ago, ends_at: 40.minutes.from_now)
    get resource_calendars_path
    expect(response.body).to include('In use')
  end
end
