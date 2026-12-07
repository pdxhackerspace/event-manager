require 'rails_helper'

RSpec.describe EventJournal, type: :model do
  let(:user) { create(:user) }
  let(:calendar) { create(:resource_calendar, name: 'Shop Laser') }

  describe '.log_calendar_change' do
    it 'records the equipment without an event' do
      journal = described_class.log_calendar_change(calendar, user, 'created')

      expect(journal.event).to be_nil
      expect(journal.resource_calendar).to eq(calendar)
      expect(journal.change_data['equipment']).to eq('Shop Laser')
      expect(journal.summary).to eq('Added equipment Shop Laser')
    end

    it 'keeps the equipment name after the calendar is deleted' do
      journal = described_class.log_calendar_change(calendar, user, 'archived')
      calendar.destroy!

      expect(journal.reload.resource_calendar).to be_nil
      expect(journal.summary).to eq('Archived Shop Laser')
    end

    it 'names the member when someone else changed the reservation' do
      owner = create(:user, name: 'Ada Lovelace')
      block = create(:calendar_block, resource_calendar: calendar, user: owner)
      journal = described_class.log_calendar_change(calendar, user, 'cancelled', { 'kind' => 'reservation', 'for_member' => 'Ada Lovelace' }, block: block)

      expect(journal.calendar_block).to eq(block)
      expect(journal.summary).to eq('Cancelled a reservation on Shop Laser for Ada Lovelace')
    end
  end
end
