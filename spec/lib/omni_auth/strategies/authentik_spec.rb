require 'rails_helper'

RSpec.describe OmniAuth::Strategies::Authentik do
  describe 'DEFAULT_SCOPE' do
    it 'asks Authentik for directory groups along with the existing login scopes' do
      expect(described_class::DEFAULT_SCOPE).to eq('openid profile email member-roles groups')
    end

    it 'is the scope configured for the OmniAuth provider' do
      source = Rails.root.join('config/initializers/omniauth.rb').read
      expect(source).to include('scope: OmniAuth::Strategies::Authentik::DEFAULT_SCOPE')
    end
  end
end
