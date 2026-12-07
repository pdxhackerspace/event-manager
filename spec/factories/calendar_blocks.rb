FactoryBot.define do
  factory :calendar_block do
    resource_calendar
    user
    kind { 'reservation' }
    status { 'active' }
    starts_at { 2.days.from_now.in_time_zone.change(hour: 14, min: 0, sec: 0, usec: 0) }
    ends_at { starts_at + 1.hour }
  end
end
