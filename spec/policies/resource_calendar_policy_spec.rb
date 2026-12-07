require 'rails_helper'

RSpec.describe ResourceCalendarPolicy, type: :policy do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, directory_groups: ['Laser Users']) }
  let(:trainer) { create(:user, directory_groups: ['Laser Trainers']) }
  let(:calendar) { create(:resource_calendar, user_groups: ['Laser Users'], trainer_groups: ['Laser Trainers']) }

  describe 'show?' do
    it 'allows a visitor to see a public calendar' do
      expect(described_class.new(nil, calendar).show?).to be true
    end

    it 'hides a members calendar from a visitor' do
      calendar.update!(visibility: 'members')
      expect(described_class.new(nil, calendar).show?).to be false
    end

    it 'shows a members calendar to a signed-in user' do
      calendar.update!(visibility: 'members')
      expect(described_class.new(member, calendar).show?).to be true
    end
  end

  describe 'management' do
    it 'lets an admin create, archive, and delete' do
      policy = described_class.new(admin, calendar)
      expect(policy.create?).to be true
      expect(policy.archive?).to be true
      expect(policy.destroy?).to be true
    end

    it 'refuses management to a trainer who is not an admin' do
      policy = described_class.new(trainer, calendar)
      expect(policy.create?).to be false
      expect(policy.update?).to be false
      expect(policy.archive?).to be false
    end

    it 'makes an archived calendar read-only for an admin' do
      calendar.update!(archived_at: Time.current)
      policy = described_class.new(admin, calendar)
      expect(policy.update?).to be false
      expect(policy.archive?).to be false
      expect(policy.show?).to be true
    end
  end

  describe 'set_out_of_service?' do
    it 'allows a trainer' do
      expect(described_class.new(trainer, calendar).set_out_of_service?).to be true
    end

    it 'allows an admin' do
      expect(described_class.new(admin, calendar).set_out_of_service?).to be true
    end

    it 'refuses a member' do
      expect(described_class.new(member, calendar).set_out_of_service?).to be false
    end

    it 'refuses a trainer once the calendar is archived' do
      calendar.update!(archived_at: Time.current)
      expect(described_class.new(trainer, calendar).set_out_of_service?).to be false
    end
  end

  describe 'Scope' do
    before do
      create(:resource_calendar, name: 'Public Laser')
      create(:resource_calendar, :members_only, name: 'Members Laser')
      create(:resource_calendar, :archived, name: 'Old Laser')
    end

    it 'shows a visitor only public calendars that are not archived' do
      names = described_class::Scope.new(nil, ResourceCalendar.all).resolve.map(&:name)
      expect(names).to contain_exactly('Public Laser')
    end

    it 'shows a signed-in user members calendars and hides archived ones' do
      names = described_class::Scope.new(member, ResourceCalendar.all).resolve.map(&:name)
      expect(names).to contain_exactly('Public Laser', 'Members Laser')
    end

    it 'shows an admin archived calendars too' do
      names = described_class::Scope.new(admin, ResourceCalendar.all).resolve.map(&:name)
      expect(names).to contain_exactly('Public Laser', 'Members Laser', 'Old Laser')
    end
  end
end
