require 'rails_helper'

RSpec.describe 'Equipment maintenance and out of service' do
  before { ActiveJob::Base.queue_adapter = :test }

  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], trainer_groups: ['Trainers'], slot_minutes: 30, name: 'Shop Laser') }
  let(:owner) { create(:user, directory_groups: ['Members'], name: 'Ada Lovelace', email: 'ada-secret@example.com') }
  let(:trainer) { create(:user, directory_groups: ['Trainers']) }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0) }
  let!(:reservation) do
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: starts, ends_at: starts + 1.hour, note: 'Project night secret')
  end

  def maintenance_params(confirm: nil)
    {
      calendar_block: {
        kind: 'maintenance',
        starts_at: starts.strftime('%Y-%m-%dT%H:%M'),
        ends_at: (starts + 1.hour).strftime('%Y-%m-%dT%H:%M'),
        note: 'Replacing the belt',
        confirm_cancel: confirm
      }.compact
    }
  end

  it 'shows the reservation and waits for confirmation' do
    sign_in trainer
    post resource_calendar_calendar_blocks_path(calendar), params: maintenance_params

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('Ada Lovelace')
    expect(response.body).to include('Cancel these reservations')
    expect(response.body).not_to include('Project night secret')
    expect(reservation.reload).to be_active
  end

  it 'cancels the reservation and emails the owner after confirmation' do
    sign_in trainer
    expect do
      post resource_calendar_calendar_blocks_path(calendar), params: maintenance_params(confirm: '1')
    end.to have_enqueued_mail(CalendarBlockMailer, :cancelled_for_maintenance)

    expect(response).to redirect_to(resource_calendar_path(calendar))
    expect(reservation.reload).to be_cancelled
    expect(calendar.calendar_blocks.where(kind: 'maintenance')).to exist
  end

  it 'marks the machine out of service without cancelling the reservation' do
    sign_in trainer
    expect do
      post out_of_service_resource_calendar_path(calendar), params: { out_of_service_note: 'Belt broke' }
    end.to have_enqueued_mail(CalendarBlockMailer, :out_of_service)

    expect(calendar.reload).to be_out_of_service
    expect(calendar.out_of_service_note).to eq('Belt broke')
    expect(reservation.reload).to be_active
  end

  it 'does not email a reservation that is more than a week away' do
    later = 10.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0)
    create(:calendar_block, resource_calendar: calendar, user: owner, starts_at: later, ends_at: later + 1.hour)
    reservation.update!(status: 'cancelled')
    sign_in trainer

    expect do
      post out_of_service_resource_calendar_path(calendar), params: { out_of_service_note: 'Belt broke' }
    end.not_to have_enqueued_mail(CalendarBlockMailer, :out_of_service)
  end

  it 'brings the machine back in service' do
    calendar.update!(out_of_service_since: Time.current, out_of_service_note: 'Belt broke')
    sign_in trainer
    post back_in_service_resource_calendar_path(calendar)

    expect(calendar.reload).not_to be_out_of_service
    expect(calendar.out_of_service_note).to be_nil
  end

  it 'refuses a member who tries to take it out of service' do
    sign_in owner
    post out_of_service_resource_calendar_path(calendar), params: { out_of_service_note: 'Nope' }

    expect(calendar.reload).not_to be_out_of_service
  end
end
