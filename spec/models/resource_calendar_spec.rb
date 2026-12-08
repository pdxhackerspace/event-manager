require 'rails_helper'

RSpec.describe ResourceCalendar, type: :model do
  describe 'validations' do
    subject { build(:resource_calendar) }

    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to belong_to(:location).optional }

    it 'rejects a name that differs only by case' do
      create(:resource_calendar, name: 'Laser Cutter')
      duplicate = build(:resource_calendar, name: 'laser cutter')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:name]).to be_present
    end
  end

  describe 'slug' do
    it 'builds a slug from the name' do
      calendar = create(:resource_calendar, name: 'Laser Cutter')
      expect(calendar.slug).to eq('laser-cutter')
    end

    it 'adds a suffix when the slug is already taken' do
      create(:resource_calendar, name: 'Laser Cutter')
      calendar = create(:resource_calendar, name: 'Laser Cutter!')
      expect(calendar.slug).to eq('laser-cutter-1')
    end

    it 'keeps a slug an admin typed' do
      calendar = create(:resource_calendar, name: 'Laser Cutter', slug: 'shop-laser')
      expect(calendar.slug).to eq('shop-laser')
    end
  end

  describe 'group lists' do
    it 'splits comma-separated names and drops blanks' do
      calendar = build(:resource_calendar, user_groups: ' Members, Members , Laser Users, ')
      expect(calendar.user_groups).to eq(['Members', 'Laser Users'])
      expect(calendar.user_groups_text).to eq('Members, Laser Users')
    end
  end

  describe 'limits' do
    it 'rejects a slot that does not divide a day' do
      calendar = build(:resource_calendar, slot_minutes: 7)
      expect(calendar).not_to be_valid
      expect(calendar.errors[:slot_minutes]).to include('must divide a day evenly')
    end

    it 'rejects a non-positive duration limit' do
      calendar = build(:resource_calendar, max_duration_minutes: 0)
      expect(calendar).not_to be_valid
    end
  end

  describe 'status' do
    it 'is available by default' do
      expect(build(:resource_calendar).status_label).to eq('Available')
    end

    it 'is out of service when that timestamp is set' do
      expect(build(:resource_calendar, :out_of_service).status_label).to eq('Out of service')
    end

    it 'is archived ahead of out of service' do
      calendar = build(:resource_calendar, :archived, :out_of_service)
      expect(calendar.status_label).to eq('Archived')
    end
  end

  describe '#role_for' do
    let(:calendar) do
      build(:resource_calendar, user_groups: ['Members', 'Laser Users'], trainer_groups: ['Laser Trainers'])
    end

    it 'treats a visitor as a viewer' do
      expect(calendar.role_for(nil)).to eq(:viewer)
      expect(calendar.member?(nil)).to be false
    end

    it 'treats an admin as a trainer and a member' do
      admin = build(:user, :admin)
      expect(calendar.trainer?(admin)).to be true
      expect(calendar.member?(admin)).to be true
    end

    it 'treats someone in a trainer group as a trainer' do
      user = build(:user, directory_groups: ['Laser Trainers'])
      expect(calendar.role_for(user)).to eq(:trainer)
    end

    it 'grants member access when any listed group matches' do
      user = build(:user, directory_groups: ['Laser Users'])
      expect(calendar.role_for(user)).to eq(:member)
    end

    it 'requires every group when that option is on' do
      calendar.require_all_user_groups = true
      partial = build(:user, directory_groups: ['Laser Users'])
      complete = build(:user, directory_groups: ['Members', 'Laser Users'])

      expect(calendar.role_for(partial)).to eq(:viewer)
      expect(calendar.role_for(complete)).to eq(:member)
    end

    it 'does not grant member access when no groups are listed' do
      calendar.user_groups = []
      user = build(:user, directory_groups: ['Members'])
      expect(calendar.role_for(user)).to eq(:viewer)
    end
  end

  describe '#trainer_emails' do
    let(:calendar) { build(:resource_calendar, trainer_groups: ['Laser Trainers']) }

    it 'is nil when the directory cannot list members' do
      allow(DirectoryGroups).to receive(:members_of).with('Laser Trainers').and_return(nil)
      expect(calendar.trainer_emails).to be_nil
    end

    it 'returns one entry per email address' do
      allow(DirectoryGroups).to receive(:members_of).and_return(['Ada@Example.com', 'ada@example.com', 'grace@example.com'])
      expect(calendar.trainer_emails).to eq(['Ada@Example.com', 'grace@example.com'])
    end

    it 'is nil when no trainer groups are configured' do
      calendar.trainer_groups = []
      expect(calendar.trainer_emails).to be_nil
    end
  end

  describe 'location' do
    it 'clears the location when that place is deleted' do
      location = create(:location, name: 'Shop')
      calendar = create(:resource_calendar, location: location)

      location.destroy!

      expect(calendar.reload.location_id).to be_nil
    end
  end
end
