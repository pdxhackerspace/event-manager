require 'rails_helper'

RSpec.describe 'GET /api/v1/occurrences', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:public_token) { 'public-query-token' }
  let(:members_token) { 'members-query-token' }

  around do |example|
    original = {
      'QUERY_API_TOKEN_PUBLIC' => ENV.fetch('QUERY_API_TOKEN_PUBLIC', nil),
      'QUERY_API_TOKEN_MEMBERS' => ENV.fetch('QUERY_API_TOKEN_MEMBERS', nil)
    }
    ENV['QUERY_API_TOKEN_PUBLIC'] = public_token
    ENV['QUERY_API_TOKEN_MEMBERS'] = members_token
    travel_to(Time.zone.local(2026, 12, 7, 15, 42)) { example.run }
  ensure
    original.each { |key, value| ENV[key] = value }
  end

  describe 'authentication' do
    it 'is 404 when both tokens are unset' do
      ENV['QUERY_API_TOKEN_PUBLIC'] = nil
      ENV['QUERY_API_TOKEN_MEMBERS'] = nil

      get '/api/v1/occurrences', headers: { 'Authorization' => "Bearer #{members_token}" }

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects a missing token' do
      get '/api/v1/occurrences'

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to include('Bearer')
    end

    it 'rejects a wrong token' do
      get '/api/v1/occurrences', headers: { 'Authorization' => 'Bearer nope' }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'does not accept the token as a query parameter' do
      get '/api/v1/occurrences', params: { token: members_token }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'counts an authenticated request' do
      expect(QueryApiMetrics).to receive(:record).with(:members)

      get_json

      expect(response).to have_http_status(:ok)
    end

    it 'does not count a rejected token' do
      expect(QueryApiMetrics).not_to receive(:record)

      get '/api/v1/occurrences', headers: { 'Authorization' => 'Bearer nope' }
    end
  end

  describe 'ordering and windows' do
    it 'lists upcoming occurrences soonest first' do
      create_once('Later', Time.zone.local(2026, 12, 12, 10, 0))
      create_once('Soon', Time.zone.local(2026, 12, 8, 10, 0))
      create_once('Middle', Time.zone.local(2026, 12, 10, 10, 0))

      expect(titles_of(get_json)).to eq(%w[Soon Middle Later])
    end

    it 'lists past occurrences latest first' do
      create_once('Oldest', Time.zone.local(2026, 12, 1, 10, 0))
      create_once('Newest', Time.zone.local(2026, 12, 5, 10, 0))
      create_once('Middle', Time.zone.local(2026, 12, 3, 10, 0))

      expect(titles_of(get_json(direction: 'past'))).to eq(%w[Newest Middle Oldest])
    end

    it 'treats an occurrence that has not ended as upcoming and in progress' do
      create_once('Live', Time.zone.local(2026, 12, 7, 15, 0))
      create_once('Done', Time.zone.local(2026, 12, 7, 10, 0))

      upcoming = get_json
      row = upcoming['occurrences'].find { |item| item['title'] == 'Live' }

      expect(row['status']).to eq('in_progress')
      expect(row['relative_text']).to eq('happening now')
      expect(titles_of(upcoming)).to eq(['Live'])
      expect(titles_of(get_json(direction: 'past'))).to eq(['Done'])
    end

    it 'uses direction only for order when start and end are both set' do
      create_once('Earlier', Time.zone.local(2026, 12, 1, 10, 0))
      create_once('Later', Time.zone.local(2026, 12, 20, 10, 0))
      window = { start: '2026-12-01', end: '2026-12-20' }

      expect(titles_of(get_json(**window, direction: 'upcoming'))).to eq(%w[Earlier Later])
      expect(titles_of(get_json(**window, direction: 'past'))).to eq(%w[Later Earlier])
    end

    it 'keeps the upcoming filter when only one date is set' do
      create_once('Past', Time.zone.local(2026, 12, 1, 10, 0))
      create_once('Future', Time.zone.local(2026, 12, 20, 10, 0))

      expect(titles_of(get_json(start: '2026-12-01'))).to eq(['Future'])
    end

    it 'includes a local midnight and excludes the previous and next day' do
      create_once('Midnight', Time.zone.local(2026, 12, 15, 0, 0))
      create_once('Before', Time.utc(2026, 12, 15, 7, 59))
      create_once('Late', Time.zone.local(2026, 12, 15, 23, 30))
      create_once('Next', Time.zone.local(2026, 12, 16, 0, 0))

      expect(titles_of(get_json(start: '2026-12-15', end: '2026-12-15'))).to eq(%w[Midnight Late])
    end

    it 'keeps the local date across the spring-forward change' do
      create_once('Previous evening', Time.utc(2026, 3, 8, 7, 30))
      create_once('After jump', Time.utc(2026, 3, 8, 10, 30))
      create_once('Next day', Time.zone.local(2026, 3, 9, 0, 30))

      expect(titles_of(get_json(start: '2026-03-08', end: '2026-03-08'))).to eq(['After jump'])
    end

    it 'keeps the local date across the fall-back change' do
      create_once('Still the first', Time.utc(2026, 11, 2, 7, 30))
      create_once('Next morning', Time.utc(2026, 11, 2, 8, 30))

      expect(titles_of(get_json(start: '2026-11-01', end: '2026-11-01'))).to eq(['Still the first'])
    end
  end

  describe 'search' do
    it 'matches one word in the title' do
      create_once('Intro to the Glowforge', Time.zone.local(2026, 12, 12, 14, 0), description: 'Bring plywood')
      create_once('Open shop', Time.zone.local(2026, 12, 13, 14, 0), description: 'General')

      expect(titles_of(get_json(q: 'glowforge'))).to eq(['Intro to the Glowforge'])
    end

    it 'requires every word, whether it is in the title or the description' do
      create_once('Intro to the Glowforge', Time.zone.local(2026, 12, 12, 14, 0), description: 'Bring plywood')

      expect(titles_of(get_json(q: 'glowforge plywood'))).to eq(['Intro to the Glowforge'])
      expect(titles_of(get_json(q: 'glowforge metal'))).to eq([])
    end

    it 'uses a date-specific title and matches it' do
      occurrence = create_once('Series title', Time.zone.local(2026, 12, 12, 14, 0), description: 'General')
      occurrence.update!(custom_title: 'Holiday session')

      expect(titles_of(get_json)).to eq(['Holiday session'])
      expect(titles_of(get_json(q: 'holiday'))).to eq(['Holiday session'])
    end

    it 'matches a custom description' do
      occurrence = create_once('Shop time', Time.zone.local(2026, 12, 12, 14, 0), description: 'General')
      occurrence.update!(custom_description: 'Closed-toe shoes required')

      expect(titles_of(get_json(q: 'shoes'))).to eq(['Shop time'])
    end

    it 'matches the equipment name' do
      laser = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create_once('Morning class', Time.zone.local(2026, 12, 12, 14, 0), resource_calendar: laser, description: 'Welcome')

      expect(titles_of(get_json(q: 'cutter'))).to eq(['Morning class'])
    end

    it 'sorts a full title match ahead of another row at the same start time' do
      at = Time.zone.local(2026, 12, 12, 14, 0)
      create_once('Shop time', at, description: 'Laser safety class')
      create_once('Laser safety', at, description: 'Bring glasses')

      expect(titles_of(get_json(q: 'laser safety'))).to eq(['Laser safety', 'Shop time'])
    end

    it 'returns an empty list when nothing matches' do
      create_once('Open shop', Time.zone.local(2026, 12, 12, 14, 0))

      json = get_json(q: 'glowforge')

      expect(response).to have_http_status(:ok)
      expect(json).to include('count' => 0, 'more' => false, 'occurrences' => [], 'timezone' => 'America/Los_Angeles')
    end
  end

  describe 'visibility' do
    it 'masks members and private events for the public token' do
      create_once('Public Workshop', Time.zone.local(2026, 12, 10, 10, 0), description: 'Bring a project')
      create_once('Members Workshop', Time.zone.local(2026, 12, 10, 11, 0), visibility: 'members', open_to: 'members')
      create_once('Private Workshop', Time.zone.local(2026, 12, 10, 12, 0), visibility: 'private', open_to: 'private')

      json = get_json(token: public_token)
      masked = json['occurrences'].last

      expect(titles_of(json)).to eq(['Public Workshop', 'Private Event', 'Private Event'])
      expect(masked['starts_at']).to be_present
      expect(masked['hosts']).to eq([])
      expect(masked['description']).to be_nil
      expect(masked['url']).to be_nil
    end

    it 'shows members events to the members token and still masks private ones' do
      create_once('Public Workshop', Time.zone.local(2026, 12, 10, 10, 0))
      create_once('Members Workshop', Time.zone.local(2026, 12, 10, 11, 0), visibility: 'members', open_to: 'members')
      create_once('Private Workshop', Time.zone.local(2026, 12, 10, 12, 0), visibility: 'private', open_to: 'private')

      expect(titles_of(get_json)).to eq(['Public Workshop', 'Members Workshop', 'Private Event'])
    end

    it 'does not let a search match a masked event' do
      create_once('Secret Laser', Time.zone.local(2026, 12, 10, 11, 0), visibility: 'members', open_to: 'members')

      expect(titles_of(get_json(q: 'secret', token: public_token))).to eq([])
      expect(titles_of(get_json(q: 'secret'))).to eq(['Secret Laser'])
    end

    it 'omits drafts and deleted rows' do
      create_once('Visible', Time.zone.local(2026, 12, 10, 10, 0))
      create(:event, title: 'Draft', draft: true, start_time: Time.zone.local(2026, 12, 10, 11, 0))
      deleted = create_once('Deleted series', Time.zone.local(2026, 12, 10, 12, 0))
      deleted.event.destroy
      dropped = create_once('Deleted date', Time.zone.local(2026, 12, 10, 13, 0))
      dropped.destroy

      expect(titles_of(get_json)).to eq(['Visible'])
    end

    it 'returns cancelled, postponed, and relocated occurrences' do
      cancelled = create_once('Cancelled class', Time.zone.local(2026, 12, 10, 10, 0))
      cancelled.update!(status: 'cancelled', cancellation_reason: 'Weather')
      postponed = create_once('Postponed class', Time.zone.local(2026, 12, 11, 10, 0))
      postponed.update!(status: 'postponed', cancellation_reason: 'Speaker unavailable',
                        postponed_until: Time.zone.local(2026, 12, 18, 10, 0))
      relocated = create_once('Moved class', Time.zone.local(2026, 12, 12, 10, 0), location: create(:location, name: 'Hall'))
      relocated.update!(status: 'relocated', relocated_to: 'Annex', cancellation_reason: 'Pipe burst')

      rows = get_json['occurrences'].index_by { |row| row['title'] }

      expect(rows['Cancelled class']).to include('status' => 'cancelled', 'status_text' => 'Weather')
      expect(rows['Postponed class']['status']).to eq('postponed')
      expect(rows['Postponed class']['status_text']).to include('Speaker unavailable')
      expect(rows['Moved class']).to include('status' => 'relocated', 'location' => 'Annex')
    end
  end

  describe 'limits and parameters' do
    it 'defaults to five rows and sets more when the limit cuts the list' do
      6.times { |i| create_once("Day #{i}", Time.zone.local(2026, 12, 8, 10, 0) + i.days) }

      json = get_json

      expect(json['count']).to eq(5)
      expect(json['more']).to be(true)
      expect(titles_of(json)).to eq(['Day 0', 'Day 1', 'Day 2', 'Day 3', 'Day 4'])
    end

    it 'returns every row when the limit covers them' do
      2.times { |i| create_once("Day #{i}", Time.zone.local(2026, 12, 8, 10, 0) + i.days) }

      json = get_json(limit: 20)

      expect(json['count']).to eq(2)
      expect(json['more']).to be(false)
    end

    it 'names the bad parameter' do
      [
        [{ direction: 'sideways' }, 'direction'],
        [{ start: '2026-13-01' }, 'start'],
        [{ end: '2026-02-31' }, 'end'],
        [{ kind: 'party' }, 'kind'],
        [{ resource: 'no-such-machine' }, 'resource'],
        [{ event_ids: '1,no' }, 'event_ids'],
        [{ limit: '0' }, 'limit'],
        [{ limit: '21' }, 'limit']
      ].each do |params, name|
        get_json(**params)

        expect(response).to have_http_status(:bad_request)
        expect(JSON.parse(response.body)['error']).to include(name)
      end
    end
  end

  describe 'kinds, resources, and names' do
    it 'filters events, training, reservations, and maintenance' do
      laser = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      printer = create(:resource_calendar, slug: 'printer', name: 'Printer')
      create_once('Laser class', Time.zone.local(2026, 12, 12, 14, 0), resource_calendar: laser)
      create_once('Open house', Time.zone.local(2026, 12, 15, 14, 0))
      create(:calendar_block, resource_calendar: laser, starts_at: Time.zone.local(2026, 12, 13, 14, 0),
                              ends_at: Time.zone.local(2026, 12, 13, 15, 0))
      create(:calendar_block, resource_calendar: printer, kind: 'maintenance', note: 'Align belts',
                              starts_at: Time.zone.local(2026, 12, 14, 9, 0), ends_at: Time.zone.local(2026, 12, 14, 10, 0))

      expect(titles_of(get_json(kind: 'event'))).to eq(['Open house'])
      expect(titles_of(get_json(kind: 'training'))).to eq(['Laser class'])
      expect(titles_of(get_json(kind: 'reservation'))).to eq(['Laser cutter'])
      expect(titles_of(get_json(resource: 'printer'))).to eq(['Printer'])
    end

    it 'leaves out a reserver who did not opt in, including for the members token' do
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, show_name: false, user: create(:user, name: 'Sam'),
                              starts_at: Time.zone.local(2026, 12, 13, 14, 0), ends_at: Time.zone.local(2026, 12, 13, 15, 0))

      expect(get_json['occurrences'].sole['hosts']).to eq([])
    end

    it 'includes a reserver who opted in on their profile' do
      user = create(:user, name: 'Sam', show_name_on_reservations: true)
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, user: user,
                              starts_at: Time.zone.local(2026, 12, 13, 14, 0), ends_at: Time.zone.local(2026, 12, 13, 15, 0))

      expect(get_json(token: public_token)['occurrences'].sole['hosts']).to eq(['Sam'])
    end

    it 'masks a members-only equipment calendar for the public token' do
      calendar = create(:resource_calendar, :members_only, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, show_name: true, user: create(:user, name: 'Sam'),
                              starts_at: Time.zone.local(2026, 12, 13, 14, 0), ends_at: Time.zone.local(2026, 12, 13, 15, 0))

      public_row = get_json(token: public_token)['occurrences'].sole
      members_row = get_json['occurrences'].sole

      expect(public_row).to include('title' => 'Private Event', 'resource' => nil, 'hosts' => [])
      expect(public_row['starts_at']).to be_present
      expect(members_row).to include('title' => 'Laser cutter', 'kind' => 'reservation', 'hosts' => ['Sam'])
    end

    it 'does not search a reservation note' do
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, note: 'birthday surprise',
                              starts_at: Time.zone.local(2026, 12, 13, 14, 0), ends_at: Time.zone.local(2026, 12, 13, 15, 0))

      expect(titles_of(get_json(q: 'birthday'))).to eq([])
    end

    it 'matches a maintenance note and keeps the note public' do
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, kind: 'maintenance', note: 'Replace the tube',
                              starts_at: Time.zone.local(2026, 12, 14, 9, 0), ends_at: Time.zone.local(2026, 12, 14, 10, 0))

      row = get_json(q: 'tube')['occurrences'].sole

      expect(row).to include('title' => 'Laser cutter', 'kind' => 'maintenance', 'description' => 'Replace the tube')
    end

    it 'returns a cancelled reservation' do
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, status: 'cancelled', cancellation_reason: 'Plans changed',
                              starts_at: Time.zone.local(2026, 12, 13, 14, 0), ends_at: Time.zone.local(2026, 12, 13, 15, 0))

      expect(get_json['occurrences'].sole).to include('status' => 'cancelled', 'status_text' => 'Plans changed')
    end

    it 'limits the list to the requested events' do
      keep = create_once('Keep', Time.zone.local(2026, 12, 10, 10, 0))
      create_once('Drop', Time.zone.local(2026, 12, 11, 10, 0))
      calendar = create(:resource_calendar, slug: 'laser-cutter', name: 'Laser cutter')
      create(:calendar_block, resource_calendar: calendar, starts_at: Time.zone.local(2026, 12, 12, 10, 0),
                              ends_at: Time.zone.local(2026, 12, 12, 11, 0))

      expect(titles_of(get_json(event_ids: keep.event_id.to_s))).to eq(['Keep'])
    end
  end

  describe 'wording for the model' do
    it 'writes the local time out and leaves banners off' do
      user = create(:user, name: 'Sam')
      location = create(:location, name: 'Laser room')
      occurrence = create_once('Intro to the Glowforge', Time.zone.local(2026, 12, 12, 14, 0),
                               user: user, location: location, description: 'Safety, focus, materials.', open_to: 'members')
      row = get_json['occurrences'].sole

      expect(row['when_text']).to eq('Saturday, December 12, 2026, 2:00 PM to 4:00 PM PST')
      expect(row['relative_text']).to eq('in 5 days')
      expect(row).to include('kind' => 'event', 'status' => 'scheduled', 'location' => 'Laser room',
                             'open_to' => 'members', 'hosts' => ['Sam'], 'description' => 'Safety, focus, materials.')
      expect(row['url']).to end_with("/occurrences/#{occurrence.slug}")
      expect(row.keys).not_to include('banner_url')
      expect(get_json['now']).to eq(Time.zone.local(2026, 12, 7, 15, 42).iso8601)
    end

    it 'reuses the schedule description shown on the event page' do
      event = create(:event, :monthly, title: 'Monthly shop', start_time: Time.zone.local(2026, 12, 12, 14, 0))
      text = ApplicationController.helpers.schedule_description(event)

      expect(get_json['occurrences']).to all(include('recurrence_text' => text))
    end

    it 'says whether an RSVP is required and how many spots are left' do
      event = create(:event, :rsvp, title: 'Glowforge class', capacity: 6, duration: 120,
                                    start_time: Time.zone.local(2026, 12, 12, 14, 0))
      occurrence = event.occurrences.order(:id).sole
      4.times { create(:rsvp, event_occurrence: occurrence) }

      expect(get_json['occurrences'].sole['rsvp']).to include(
        'enabled' => true, 'requirement' => 'required', 'capacity' => 6, 'spots_left' => 2
      )
    end

    it 'reports that an event without RSVPs does not require one' do
      create_once('Open house', Time.zone.local(2026, 12, 12, 14, 0))

      expect(get_json['occurrences'].sole['rsvp']).to include(
        'enabled' => false, 'requirement' => 'none', 'capacity' => nil, 'spots_left' => nil
      )
    end

    it 'returns plain text cut to 500 characters, preferring a custom description' do
      occurrence = create_once('Long', Time.zone.local(2026, 12, 12, 14, 0), description: 'a' * 600)
      occurrence.update!(custom_description_html: '<p>Hello <b>there</b></p>')

      expect(get_json['occurrences'].sole['description']).to eq('Hello there')

      occurrence.update!(custom_description: nil, custom_description_html: nil)
      occurrence.event.update!(description: 'b' * 600)

      expect(get_json['occurrences'].sole['description'].length).to eq(500)
    end
  end

  def get_json(token: members_token, **params)
    get '/api/v1/occurrences', params: params, headers: { 'Authorization' => "Bearer #{token}" }
    JSON.parse(response.body)
  end

  def titles_of(json)
    json.fetch('occurrences').map { |row| row.fetch('title') }
  end

  def create_once(title, at, **attrs)
    event = create(:event, title: title, start_time: at, duration: 120, **attrs)
    event.occurrences.order(:id).sole
  end
end
