require 'rails_helper'

RSpec.describe 'Equipment blocked by events' do
  let(:place) { create(:location, name: 'Shop') }
  let(:elsewhere) { create(:location, name: 'Hall') }
  let(:starts) { 3.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0) }
  let(:range) { starts...(starts + 1.hour) }

  def scheduled(attrs = {})
    create(:event, { start_time: starts, duration: 60, location: place, title: 'Laser class' }.merge(attrs))
  end

  def blocks?(calendar)
    calendar.blocking_occurrences(range).exists?
  end

  it 'blocks a class linked to the machine when location blocking is off' do
    calendar = create(:resource_calendar, location: elsewhere, location_blocking: 'none')
    scheduled(resource_calendar: calendar, location: elsewhere)
    expect(blocks?(calendar)).to be true
  end

  it 'ignores an event at the location when blocking is off' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'none')
    scheduled
    expect(blocks?(calendar)).to be false
  end

  it 'blocks a busy event at the location when only busy time counts' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'busy_only')
    scheduled(busy: true)
    expect(blocks?(calendar)).to be true
  end

  it 'blocks an approved exclusive event when only busy time counts' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'busy_only')
    scheduled(exclusive_status: 'approved')
    expect(blocks?(calendar)).to be true
  end

  it 'ignores an ordinary event when only busy time counts' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'busy_only')
    scheduled
    expect(blocks?(calendar)).to be false
  end

  it 'ignores a pending exclusive request when only busy time counts' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'busy_only')
    scheduled(exclusive_status: 'pending')
    expect(blocks?(calendar)).to be false
  end

  it 'blocks every published event at the location' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'all')
    scheduled
    expect(blocks?(calendar)).to be true
  end

  it 'ignores an event in a different place' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'all')
    scheduled(location: elsewhere)
    expect(blocks?(calendar)).to be false
  end

  it 'uses the date location when that date moves' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'all')
    event = scheduled(location: elsewhere)
    event.occurrences.first.update!(location: place)
    expect(blocks?(calendar)).to be true
  end

  it 'ignores a draft and a cancelled date' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'all')
    scheduled(draft: true, title: 'Draft class')
    cancelled = scheduled(title: 'Called off')
    cancelled.occurrences.first.update!(status: 'cancelled', cancellation_reason: 'Called off')
    expect(blocks?(calendar)).to be false
  end

  it 'does not treat a class that ends when the reservation starts as overlap' do
    calendar = create(:resource_calendar, location: place, location_blocking: 'all')
    scheduled(start_time: starts - 1.hour)
    expect(blocks?(calendar)).to be false
  end

  it 'lists upcoming training linked to the machine' do
    calendar = create(:resource_calendar)
    scheduled(resource_calendar: calendar, location: nil)
    expect(calendar.upcoming_training.map { |occurrence| occurrence.event.title }).to eq(['Laser class'])
  end
end
