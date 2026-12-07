require 'rails_helper'

RSpec.describe 'Equipment feeds and embeds' do
  include ActiveSupport::Testing::TimeHelpers

  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], slot_minutes: 30, name: 'Shop Laser') }
  let(:owner) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace', email: 'ada-secret@example.com') }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0) }

  before do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour, note: 'Project night secret')
  end

  it 'embeds the week as an anonymous viewer without a frame header' do
    sign_in owner
    get embed_resource_calendar_path(calendar, week: starts.to_date)

    expect(response).to have_http_status(:success)
    expect(response.headers['X-Frame-Options']).to be_nil
    expect(response.body).to include('Reserved')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')
    expect(response.body).not_to include('Sign in')
  end

  it 'shows the kiosk as an anonymous viewer' do
    travel_to(starts + 10.minutes) do
      sign_in owner
      get now_resource_calendar_path(calendar)

      expect(response.headers['X-Frame-Options']).to be_nil
      expect(response.body).to include('Reserved')
      expect(response.body).not_to include('Ada Lovelace')
      expect(response.body).not_to include('Project night secret')
    end
  end

  it 'lists a blocking event as unavailable and hides the reservation name' do
    create(:event, title: 'Laser class', resource_calendar: calendar, start_time: starts + 2.hours, duration: 60)
    sign_in owner
    get ical_resource_calendar_path(calendar)

    expect(response.body).to include('SUMMARY:Reserved')
    expect(response.body).to include('SUMMARY:Unavailable: Laser class')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'publishes only that member’s reservations, with the equipment name' do
    other = create(:user, directory_groups: ['Members'])
    create(:calendar_block, resource_calendar: calendar, user: other, starts_at: starts + 3.hours, ends_at: starts + 4.hours)
    get reservation_feed_path(owner.ensure_reservation_feed_token)

    expect(response.body).to include('SUMMARY:Shop Laser: Ada Lovelace')
    expect(response.body).to include('Project night secret')
    expect(response.body).not_to include("UID:block-#{CalendarBlock.order(:id).last.id}@")
  end

  it 'rejects an unknown reservation feed' do
    get reservation_feed_path('missing-token')
    expect(response).to have_http_status(:not_found)
  end

  it 'leaves a finished reservation off the personal feed' do
    travel_to(starts + 2.hours) do
      get reservation_feed_path(owner.ensure_reservation_feed_token)
      expect(response.body).not_to include('SUMMARY:Shop Laser')
    end
  end

  it 'refuses a members-only embed to a visitor' do
    hidden = create(:resource_calendar, :members_only)
    get embed_resource_calendar_path(hidden)
    expect(response).to redirect_to(root_path)
  end

  it 'returns an SVG QR code of the equipment page' do
    get qr_resource_calendar_path(calendar)

    expect(response).to have_http_status(:success)
    expect(response.media_type).to eq('image/svg+xml')
    expect(response.body).to include('<svg')
  end

  it 'keeps the same feed token once it has been created' do
    first = owner.ensure_reservation_feed_token
    expect(owner.ensure_reservation_feed_token).to eq(first)
  end

  it 'links the feeds from the equipment page' do
    sign_in owner
    get resource_calendar_path(calendar)

    expect(response.body).to include(ical_resource_calendar_path(calendar))
    expect(response.body).to include(embed_resource_calendar_path(calendar))
    expect(response.body).to include(reservation_feed_path(owner.reload.reservation_feed_token))
  end
end
