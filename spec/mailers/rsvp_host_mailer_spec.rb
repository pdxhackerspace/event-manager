require 'rails_helper'

RSpec.describe RsvpHostMailer, type: :mailer do
  let(:host) { create(:user, name: 'Host Person', email: 'host@example.com') }
  let(:event) { create(:event, :rsvp, user: host, start_time: 4.days.from_now) }
  let(:occurrence) { event.occurrences.order(:occurs_at).first }
  let(:member) { create(:user, username: 'ada', name: 'Ada Lovelace', email: 'ada@example.com') }
  let(:rsvp) { create(:rsvp, event_occurrence: occurrence, user: member, name: member.name, email: member.email) }

  before { SiteConfig.current }

  it 'shows the username and not the email address' do
    body = described_class.rsvp_activity(host, rsvp, 'confirmed').text_part.body.decoded

    expect(body).to include('ada')
    expect(body).to include('is confirmed for')
    expect(body).not_to include('ada@example.com')
    expect(body).not_to include('Ada Lovelace')
    expect(body).to include('Email preferences')
  end

  it 'says when the date is full' do
    message = described_class.rsvp_activity(host, rsvp, 'filled')

    expect(message.subject).to include('is full')
    expect(message.text_part.body.decoded).to include("#{event.title} is now full. ada took the last spot.")
    expect(message.text_part.body.decoded).not_to include('ada@example.com')
  end

  it 'names a cancellation and a wait-list join' do
    cancelled = described_class.rsvp_activity(host, rsvp, 'cancelled').text_part.body.decoded
    waiting = described_class.rsvp_activity(host, rsvp, 'waitlisted').text_part.body.decoded

    expect(cancelled).to include('ada cancelled their RSVP')
    expect(waiting).to include('ada joined the wait list')
  end
end
