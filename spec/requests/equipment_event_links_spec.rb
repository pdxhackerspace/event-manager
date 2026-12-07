require 'rails_helper'

RSpec.describe 'Events linked to equipment' do
  let(:place) { create(:location, name: 'Shop') }
  let(:starts) { 4.days.from_now.in_time_zone.change(hour: 15, min: 0, sec: 0) }
  let(:calendar) { create(:resource_calendar, location: place, location_blocking: 'all', name: 'Shop Laser', user_groups: ['Members']) }
  let(:owner) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace', email: 'ada-secret@example.com') }
  let(:host) { create(:user, :can_create_events) }

  def event_params(overrides = {})
    {
      event: {
        title: 'Open shop',
        description: 'Hands on',
        start_time: starts,
        duration: 60,
        recurrence_type: 'once',
        visibility: 'public',
        open_to: 'public',
        location_id: place.id
      }.merge(overrides)
    }
  end

  it 'shows the class as unavailable and lists it as training' do
    event = create(:event, title: 'Laser class', resource_calendar: calendar, location: place, start_time: starts, duration: 60)
    get resource_calendar_path(calendar, week: starts.to_date, view: 'list')

    expect(response.body).to include('Unavailable: Laser class')
    expect(response.body).to include(event_occurrence_path(event.occurrences.first))
    expect(response.body).to include('Training')
  end

  it 'warns about a reservation and still lets the event be saved' do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour, note: 'Project night secret')
    sign_in host

    get conflict_check_events_path, params: event_params
    expect(response.body).to include('Reserved on Shop Laser')
    expect(response.body).not_to include('Ada Lovelace')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')

    expect { post events_path, params: event_params }.to change(Event, :count).by(1)
    follow_redirect!
    expect(response.body).to include('Equipment is already reserved')
    expect(response.body).not_to include('ada-secret@example.com')
    expect(response.body).not_to include('Project night secret')
  end

  it 'shows the equipment field to a trainer and an admin' do
    create(:resource_calendar, trainer_groups: ['Trainers'], name: 'Trainer Laser')
    sign_in create(:user, :can_create_events, directory_groups: ['Trainers'])
    get new_event_path
    expect(response.body).to include('Trainer Laser')

    sign_in create(:user, :admin)
    get new_event_path
    expect(response.body).to include('Trainer Laser')
  end

  it 'hides the equipment field from a host who is not a trainer' do
    create(:resource_calendar, trainer_groups: ['Trainers'], name: 'Trainer Laser')
    sign_in host
    get new_event_path
    expect(response.body).not_to include('Trainer Laser')
  end

  it 'lets a trainer attach a machine they train on' do
    machine = create(:resource_calendar, trainer_groups: ['Trainers'], name: 'Trainer Laser')
    sign_in create(:user, :can_create_events, directory_groups: ['Trainers'])
    post events_path, params: event_params(resource_calendar_id: machine.id, location_id: nil)

    expect(Event.find_by(title: 'Open shop').resource_calendar).to eq(machine)
  end

  it 'ignores a machine a host is not allowed to assign' do
    machine = create(:resource_calendar, trainer_groups: ['Trainers'], name: 'Trainer Laser')
    sign_in host
    post events_path, params: event_params(resource_calendar_id: machine.id)

    expect(Event.find_by(title: 'Open shop').resource_calendar).to be_nil
  end

  it 'lists equipment on the location form' do
    calendar
    sign_in create(:user, :admin)
    get edit_location_path(place)
    expect(response.body).to include('Shop Laser')
  end
end
