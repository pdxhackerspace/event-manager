require 'rails_helper'

RSpec.describe CalendarBlockPolicy, type: :policy do
  let(:calendar) { create(:resource_calendar, user_groups: ['Members'], trainer_groups: ['Trainers']) }
  let(:member) { create(:user, directory_groups: ['Members']) }
  let(:trainer) { create(:user, directory_groups: ['Trainers']) }
  let(:block) { build(:calendar_block, resource_calendar: calendar, user: member) }

  it 'lets a member reserve for themselves' do
    expect(described_class.new(member, block).create?).to be true
  end

  it 'lets a trainer reserve for someone else' do
    other = build(:calendar_block, resource_calendar: calendar, user: create(:user))
    expect(described_class.new(trainer, other).create?).to be true
  end

  it 'lets a trainer schedule maintenance and refuses a member' do
    maintenance = build(:calendar_block, resource_calendar: calendar, user: trainer, kind: 'maintenance')
    expect(described_class.new(trainer, maintenance).create?).to be true
    expect(described_class.new(member, maintenance).create?).to be false
  end

  it 'lets the owner or a trainer change a reservation' do
    saved = create(:calendar_block, resource_calendar: calendar, user: member)
    expect(described_class.new(member, saved).update?).to be true
    expect(described_class.new(trainer, saved).cancel?).to be true
    expect(described_class.new(create(:user), saved).update?).to be false
  end

  it 'shows a reservation name to the owner, a trainer, and the public only after an opt-in' do
    saved = create(:calendar_block, resource_calendar: calendar, user: member)
    expect(described_class.new(member, saved).show_owner_name?).to be true
    expect(described_class.new(trainer, saved).show_owner_name?).to be true
    expect(described_class.new(nil, saved).show_owner_name?).to be false
    member.update!(show_name_on_reservations: true)
    expect(described_class.new(nil, saved).show_owner_name?).to be true
  end

  it 'shows who is doing maintenance only to a trainer' do
    maintenance = create(:calendar_block, resource_calendar: calendar, user: trainer, kind: 'maintenance')
    expect(described_class.new(trainer, maintenance).show_owner_name?).to be true
    expect(described_class.new(member, maintenance).show_owner_name?).to be false
  end

  it 'lets only the owner release an underway reservation' do
    saved = create(:calendar_block, resource_calendar: calendar, user: member, starts_at: 20.minutes.ago, ends_at: 40.minutes.from_now)
    expect(described_class.new(member, saved).release?).to be true
    expect(described_class.new(trainer, saved).release?).to be false
  end
end
