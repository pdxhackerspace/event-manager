require 'rails_helper'

RSpec.describe CalendarBlockMailer, type: :mailer do
  let(:calendar) { create(:resource_calendar, name: 'Shop Laser', out_of_service_note: 'Belt broke') }
  let(:owner) { create(:user, name: 'Ada Lovelace', email: 'ada-secret@example.com') }
  let(:reservation) do
    create(:calendar_block, resource_calendar: calendar, user: owner, note: 'Project night secret')
  end

  before { SiteConfig.current.update!(organization_name: 'Test Org') }

  def body(mail)
    mail.text_part.body.decoded
  end

  it 'tells the owner a trainer cancelled the reservation' do
    reservation.update!(status: 'cancelled')
    mail = described_class.cancelled_by_staff(reservation)

    expect(mail.to).to eq(['ada-secret@example.com'])
    expect(mail.subject).to include('[Test Org]')
    expect(body(mail)).to include('cancelled your reservation')
    expect(body(mail)).to include('Shop Laser')
    expect(body(mail)).not_to include('Project night secret')
  end

  it 'tells the owner maintenance replaced the reservation' do
    mail = described_class.cancelled_for_maintenance(reservation)

    expect(body(mail)).to include('Maintenance is scheduled')
    expect(body(mail)).not_to include('Project night secret')
  end

  it 'says the reservation is kept when the equipment is out of service' do
    mail = described_class.out_of_service(reservation)

    expect(body(mail)).to include('still on the calendar')
    expect(body(mail)).to include('Belt broke')
    expect(body(mail)).not_to include('Project night secret')
  end

  it 'says access to the equipment was removed' do
    mail = described_class.access_revoked(reservation)

    expect(body(mail)).to include('no longer have access')
    expect(mail.to).to eq(['ada-secret@example.com'])
  end
end
