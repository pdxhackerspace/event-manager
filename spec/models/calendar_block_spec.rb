require 'rails_helper'

RSpec.describe CalendarBlock, type: :model do
  describe 'overlap' do
    let(:calendar) { create(:resource_calendar) }
    let!(:existing) { create(:calendar_block, resource_calendar: calendar) }

    it 'rejects an active block that overlaps another active block' do
      overlapping = build(:calendar_block, resource_calendar: calendar, starts_at: existing.starts_at + 15.minutes, ends_at: existing.ends_at + 15.minutes)
      expect(overlapping).not_to be_valid
      expect(overlapping.errors[:base]).to include(described_class::OVERLAP_MESSAGE)
    end

    it 'allows a block that starts when another ends' do
      following = build(:calendar_block, resource_calendar: calendar, starts_at: existing.ends_at, ends_at: existing.ends_at + 1.hour)
      expect(following).to be_valid
    end

    it 'allows an overlapping block once the first is cancelled' do
      existing.update!(status: 'cancelled', cancelled_by: existing.user)
      overlapping = build(:calendar_block, resource_calendar: calendar, starts_at: existing.starts_at, ends_at: existing.ends_at)
      expect(overlapping).to be_valid
    end

    it 'is rejected by the database when validation is skipped' do
      duplicate = build(:calendar_block, resource_calendar: calendar, starts_at: existing.starts_at, ends_at: existing.ends_at)

      expect { duplicate.save(validate: false) }.to raise_error(ActiveRecord::StatementInvalid) { |error|
        expect(error.cause).to be_a(PG::ExclusionViolation)
      }
    end
  end

  describe '#covers_slot?' do
    let(:block) { build(:calendar_block, starts_at: Time.zone.local(2026, 12, 8, 14, 0), ends_at: Time.zone.local(2026, 12, 8, 15, 0)) }

    it 'covers the slot where it starts and not the slot where it ends' do
      day = Date.new(2026, 12, 8)
      expect(block.covers_slot?(day, 14 * 60, 30)).to be true
      expect(block.covers_slot?(day, 15 * 60, 30)).to be false
    end
  end

  describe 'equipment status' do
    it 'marks the calendar in use while a block is underway' do
      calendar = create(:resource_calendar)
      create(:calendar_block, resource_calendar: calendar, starts_at: 30.minutes.ago, ends_at: 30.minutes.from_now)
      expect(calendar.status_label).to eq('In use')
    end
  end
end
