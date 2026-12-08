FactoryBot.define do
  factory :resource_calendar do
    sequence(:name) { |n| "Laser #{n}" }
    visibility { 'public' }
    slot_minutes { 30 }
    location_blocking { 'none' }

    trait :members_only do
      visibility { 'members' }
    end

    trait :archived do
      archived_at { Time.current }
    end

    trait :out_of_service do
      out_of_service_since { Time.current }
      out_of_service_note { 'Mirror is cracked' }
    end
  end
end
