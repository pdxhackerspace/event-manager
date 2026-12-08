require 'rails_helper'

RSpec.describe 'Equipment calendars' do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user) }
  let!(:public_calendar) { create(:resource_calendar, name: 'Public Laser', group_name: 'Lasers') }
  let!(:members_calendar) { create(:resource_calendar, :members_only, name: 'Members Laser', group_name: 'Lasers') }

  describe 'GET /equipment' do
    it 'lists public equipment for a visitor and links it from the navigation' do
      get resource_calendars_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Public Laser')
      expect(response.body).to include('href="/equipment"')
      expect(response.body).not_to include('Members Laser')
      expect(response.body).not_to include('/equipment/new')
    end

    it 'lists members equipment for a signed-in user' do
      sign_in member
      get resource_calendars_path

      expect(response.body).to include('Public Laser')
      expect(response.body).to include('Members Laser')
    end

    it 'groups calendars and shows an out-of-service calendar' do
      create(:resource_calendar, :out_of_service, name: 'Broken Printer', group_name: 'Printers')
      get resource_calendars_path

      expect(response.body.index('Lasers')).to be < response.body.index('Printers')
      expect(response.body).to include('Out of service')
    end

    it 'hides archived equipment from visitors and shows it to admins' do
      create(:resource_calendar, :archived, name: 'Retired Lathe')

      get resource_calendars_path
      expect(response.body).not_to include('Retired Lathe')

      sign_in admin
      get resource_calendars_path
      expect(response.body).to include('Retired Lathe')
      expect(response.body).to include('New equipment')
    end
  end

  describe 'GET /equipment/:slug' do
    it 'shows a public calendar to a visitor' do
      get resource_calendar_path(public_calendar)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Public Laser')
      expect(response.body).to include('Nothing is scheduled this week')
      expect(response.body).to include('00:00')
    end

    it 'sends a visitor away from a members calendar' do
      get resource_calendar_path(members_calendar)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq('You are not authorized to perform this action.')
    end

    it 'shows a members calendar to a signed-in user' do
      sign_in member
      get resource_calendar_path(members_calendar)
      expect(response).to have_http_status(:ok)
    end

    it 'renders a list for the requested week' do
      get resource_calendar_path(public_calendar, week: '2026-12-09', view: 'list')

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Dec 7')
      expect(response.body).to include('No reservations or maintenance')
      expect(response.body).not_to include('00:00')
    end

    it 'falls back to the current week when the week parameter is invalid' do
      get resource_calendar_path(public_calendar, week: 'not-a-date')
      expect(response).to have_http_status(:ok)
    end

    it 'omits the trainer list when the directory cannot provide it' do
      public_calendar.update!(trainer_groups: ['Laser Trainers'])
      get resource_calendar_path(public_calendar)
      expect(response.body).not_to include('Trainers')
    end

    it 'lists trainer emails from the directory' do
      public_calendar.update!(trainer_groups: ['Laser Trainers'])
      allow(DirectoryGroups).to receive(:members_of).with('Laser Trainers').and_return(['ada@example.com'])

      get resource_calendar_path(public_calendar)

      expect(response.body).to include('Trainers')
      expect(response.body).to include('ada@example.com')
    end
  end

  describe 'POST /equipment' do
    let(:params) do
      {
        resource_calendar: {
          name: 'Band Saw',
          group_name: 'Wood Shop',
          user_groups: 'Members, Wood Shop',
          trainer_groups: 'Wood Trainers',
          visibility: 'members',
          slot_minutes: 60,
          location_blocking: 'busy_only',
          require_all_user_groups: '0'
        }
      }
    end

    it 'lets an admin add equipment' do
      sign_in admin

      expect { post resource_calendars_path, params: params }.to change(ResourceCalendar, :count).by(1)

      calendar = ResourceCalendar.find_by!(slug: 'band-saw')
      expect(calendar.user_groups).to eq(['Members', 'Wood Shop'])
      expect(calendar.trainer_groups).to eq(['Wood Trainers'])
      expect(response).to redirect_to(resource_calendar_path(calendar))
    end

    it 'refuses a signed-in member' do
      sign_in member

      expect { post resource_calendars_path, params: params }.not_to change(ResourceCalendar, :count)
      expect(response).to redirect_to(root_path)
    end
  end

  describe 'archiving' do
    it 'archives for an admin and then refuses edits' do
      sign_in admin
      post archive_resource_calendar_path(public_calendar)

      expect(public_calendar.reload.archived_at).to be_present
      expect(response).to redirect_to(resource_calendars_path)

      patch resource_calendar_path(public_calendar), params: { resource_calendar: { name: 'Renamed' } }
      expect(response).to redirect_to(root_path)
      expect(public_calendar.reload.name).to eq('Public Laser')
    end
  end
end
