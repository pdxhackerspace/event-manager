require 'rails_helper'

RSpec.describe 'Reservation name privacy' do
  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], trainer_groups: ['Trainers'], slot_minutes: 30, name: 'Privacy Laser') }
  let(:owner) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace', email: 'ada-secret@example.com') }
  let(:other) { create(:user, directory_groups: ['Members'], name: 'Grace Hopper') }
  let(:trainer) { create(:user, directory_groups: ['Trainers'], name: 'Trainer Kim') }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0, usec: 0) }
  let!(:reservation) do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour, note: 'Project night secret')
  end

  def week_path(format: :html, view: 'list')
    resource_calendar_path(calendar, week: starts.to_date, view: view, format: format)
  end

  it 'hides the name, email, and note from a visitor' do
    get week_path

    expect(response.body).to include('<strong>Reserved</strong>')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')
  end

  it 'hides them in the week grid, including title text' do
    get week_path(view: 'grid')

    expect(response.body).to include('Reserved</span>')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('Project night secret')
  end

  it 'hides them from another member' do
    sign_in other
    get week_path

    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')
  end

  it 'shows the name and note to the owner without the email' do
    sign_in owner
    get week_path

    expect(response.body).to include('<strong>Ada Lovelace</strong>')
    expect(response.body).to include('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'shows the name and note to a trainer' do
    sign_in trainer
    get week_path

    expect(response.body).to include('<strong>Ada Lovelace</strong>')
    expect(response.body).to include('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'hides an opted-in name when this reservation says so' do
    owner.update!(show_name_on_reservations: true)
    reservation.update!(show_name: false)
    get week_path

    expect(response.body).to include('<strong>Reserved</strong>')
    expect(response.body).not_to include('Ada Lovelace')
  end

  it 'omits the name, email, and note from JSON for a visitor' do
    get week_path(format: :json)
    entry = response.parsed_body['blocks'].first

    expect(entry['label']).to eq('Reserved')
    expect(entry).not_to have_key('note')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')
  end

  it 'includes the name and note in JSON for the owner and still omits the email' do
    sign_in owner
    get week_path(format: :json)
    entry = response.parsed_body['blocks'].first

    expect(entry['label']).to eq('Ada Lovelace')
    expect(entry['note']).to eq('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'feeds an anonymous calendar even when the owner is signed in' do
    sign_in owner
    get ical_resource_calendar_path(calendar)

    expect(response.body).to include('SUMMARY:Reserved')
    expect(response.body).to include("UID:block-#{reservation.id}@")
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'puts an opted-in name on the public feed and still hides the note and email' do
    owner.update!(show_name_on_reservations: true)
    get ical_resource_calendar_path(calendar)

    expect(response.body).to include('SUMMARY:Ada Lovelace')
    expect(response.body).not_to include('Project night secret')
    expect(response.body).not_to include('ada-secret@example.com')
  end

  it 'leaves a cancelled reservation out of the feed' do
    reservation.update!(status: 'cancelled')
    get ical_resource_calendar_path(calendar)

    expect(response.body).not_to include("UID:block-#{reservation.id}@")
  end

  it 'publishes a maintenance note and hides who is doing the work' do
    create(:calendar_block, resource_calendar: calendar, user: trainer, kind: 'maintenance',
                            starts_at: starts + 3.hours, ends_at: starts + 4.hours, note: 'Belt is public')
    get ical_resource_calendar_path(calendar)

    expect(response.body).to include('SUMMARY:Maintenance')
    expect(response.body).to include('Belt is public')
    expect(response.body).not_to include('Trainer Kim')
  end

  it 'shows the trainer who is doing maintenance' do
    create(:calendar_block, resource_calendar: calendar, user: trainer, kind: 'maintenance',
                            starts_at: starts + 3.hours, ends_at: starts + 4.hours, note: 'Belt is public')
    sign_in trainer
    get week_path

    expect(response.body).to include('Maintenance (Trainer Kim)')
    expect(response.body).to include('Belt is public')
  end

  it 'offers the name choice on the profile' do
    sign_in owner
    get edit_user_registration_path

    expect(response.body).to include('Show my name on equipment reservations')
  end

  it 'saves the profile choice' do
    sign_in owner
    patch user_registration_path, params: {
      user: { name: owner.name, email: owner.email, show_name_on_reservations: '1', current_password: 'password123' }
    }

    expect(owner.reload.show_name_on_reservations).to be true
  end

  it 'saves a per-reservation choice to hide the name' do
    sign_in owner
    later = starts + 1.day
    post resource_calendar_calendar_blocks_path(calendar), params: {
      calendar_block: {
        starts_at: later.strftime('%Y-%m-%dT%H:%M'),
        ends_at: (later + 1.hour).strftime('%Y-%m-%dT%H:%M'),
        show_name: 'false'
      }
    }

    expect(CalendarBlock.order(:id).last.show_name).to be false
  end
end
