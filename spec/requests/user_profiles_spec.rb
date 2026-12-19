require 'rails_helper'

RSpec.describe 'User profiles', type: :request do
  let(:member) do
    create(:user,
           email_reminders_enabled: true,
           favorite_emails_enabled: false,
           rsvp_emails_enabled: true)
  end

  before { SiteConfig.current }

  it 'shows the signed-in member their notification settings' do
    sign_in member

    get user_path(member)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Notification Preferences')
    expect(response.body).to include('Email me before scheduled reminders')
    expect(response.body).to include('Email me about events I follow')
    expect(response.body).to include('Email me when RSVPs change')
    expect(response.body).to include(edit_user_registration_path)

    document = response.parsed_body
    expect(document.at_xpath("//dt[contains(., 'Email me before scheduled reminders')]/following-sibling::dd[1]").text).to eq('On')
    expect(document.at_xpath("//dt[contains(., 'Email me about events I follow')]/following-sibling::dd[1]").text).to eq('Off')
    expect(document.at_xpath("//dt[contains(., 'Email me when RSVPs change')]/following-sibling::dd[1]").text).to eq('On')
  end

  it 'hides notification settings when an admin views someone else' do
    admin = create(:user, :admin)
    sign_in admin

    get user_path(member)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('Notification Preferences')
    expect(response.body).not_to include('Email me when RSVPs change')
  end
end
