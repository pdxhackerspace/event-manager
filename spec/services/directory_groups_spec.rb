require 'rails_helper'

RSpec.describe DirectoryGroups do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, email: 'ada@example.com', directory_groups: ['From Login']) }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:ldap) { instance_double(Net::LDAP) }
  let(:success) { double(code: 0, message: 'Success') }

  around do |example|
    previous = {}
    ldap_keys.each do |key|
      previous[key] = ENV.fetch(key, nil)
      ENV.delete(key)
    end
    example.run
  ensure
    previous.each do |key, value|
      value.nil? ? ENV.delete(key) : ENV[key] = value
    end
  end

  before do
    allow(Rails).to receive(:cache).and_return(cache)
  end

  def ldap_keys
    %w[LDAP_HOST LDAP_PORT LDAP_TLS LDAP_BIND_DN LDAP_BIND_PASSWORD LDAP_BASE_DN LDAP_USER_FILTER LDAP_GROUP_ATTRIBUTE LDAP_CACHE_SECONDS]
  end

  def enable_ldap
    ENV['LDAP_HOST'] = 'ldap.example.com'
    ENV['LDAP_BASE_DN'] = 'dc=example,dc=com'
  end

  def ldap_entry(distinguished_name, attributes)
    entry = Net::LDAP::Entry.new(distinguished_name)
    attributes.each { |name, values| entry[name] = Array(values) }
    entry
  end

  def capture_ldap_client
    captured = []
    allow(Net::LDAP).to receive(:new) do |built|
      captured << built
      ldap
    end
    captured
  end

  def stub_search(entries)
    allow(Net::LDAP).to receive(:new).and_return(ldap)
    allow(ldap).to receive(:get_operation_result).and_return(success)
    allow(ldap).to receive(:search) do |**_args, &block|
      Array(entries).each { |item| block&.call(item) }
      true
    end
  end

  describe '.enabled?' do
    it 'is off when LDAP_HOST is unset' do
      expect(described_class.enabled?).to be false
    end

    it 'is on when LDAP_HOST is set' do
      ENV['LDAP_HOST'] = 'ldap.example.com'
      expect(described_class.enabled?).to be true
    end
  end

  describe '.for' do
    it 'returns no groups for a missing user' do
      expect(described_class.for(nil)).to eq([])
    end

    context 'when LDAP is off' do
      it 'returns the groups stored at login' do
        expect(Net::LDAP).not_to receive(:new)
        expect(described_class.for(user)).to eq(['From Login'])
      end

      it 'returns an empty list when the login snapshot is empty' do
        user.update!(directory_groups: [])
        expect(described_class.for(user)).to eq([])
      end
    end

    context 'when LDAP is on' do
      let(:entry) do
        ldap_entry('uid=ada,ou=people,dc=example,dc=com', 'memberOf' => [
                     'cn=Laser Users,ou=groups,dc=example,dc=com',
                     'cn=Foo\, Bar,ou=groups,dc=example,dc=com',
                     'cn=Trainers,ou=groups,dc=example,dc=com',
                     'cn=Trainers,ou=other,dc=example,dc=com',
                     'cn=Hex\2cName,ou=groups,dc=example,dc=com',
                     'uid=not-a-group,ou=people,dc=example,dc=com',
                     'Already A Name'
                   ])
      end

      before do
        enable_ldap
        stub_search(entry)
      end

      it 'returns each memberOf cn and ignores the login snapshot' do
        expect(described_class.for(user)).to eq(['Laser Users', 'Foo, Bar', 'Trainers', 'Hex,Name', 'Already A Name'])
      end

      it 'escapes email characters that are special in an LDAP filter' do
        user.update!(email: 'a*)@example.com')
        captured = nil
        allow(ldap).to receive(:search) do |**kwargs, &block|
          captured = kwargs[:filter]
          block&.call(entry)
        end

        described_class.for(user)

        escaped = Net::LDAP::Filter.escape('a*)@example.com')
        expect(captured.to_s).to eq("(mail=#{escaped})")
        expect(captured.to_s).not_to include('a*)')
      end

      it 'uses LDAP_USER_FILTER and LDAP_GROUP_ATTRIBUTE when they are set' do
        ENV['LDAP_USER_FILTER'] = "(uid=#{described_class::EMAIL_PLACEHOLDER})"
        ENV['LDAP_GROUP_ATTRIBUTE'] = 'isMemberOf'
        custom = ldap_entry('uid=ada,ou=people,dc=example,dc=com', 'isMemberOf' => ['cn=Shop,ou=groups,dc=example,dc=com'])
        captured = nil
        allow(ldap).to receive(:search) do |**kwargs, &block|
          captured = kwargs
          block&.call(custom)
        end

        expect(described_class.for(user)).to eq(['Shop'])
        expect(captured[:filter].to_s).to include('uid=ada@example.com')
        expect(captured[:attributes]).to eq(['isMemberOf'])
        expect(captured[:base]).to eq('dc=example,dc=com')
      end

      it 'opens LDAPS on port 636 with the bind account by default' do
        ENV['LDAP_BIND_DN'] = 'cn=reader,dc=example,dc=com'
        ENV['LDAP_BIND_PASSWORD'] = 'secret'
        captured = capture_ldap_client
        described_class.for(user)

        expect(captured.first).to include(
          host: 'ldap.example.com',
          port: 636,
          connect_timeout: 5,
          auth: { method: :simple, username: 'cn=reader,dc=example,dc=com', password: 'secret' },
          encryption: { method: :simple_tls, tls_options: { verify_mode: OpenSSL::SSL::VERIFY_PEER } }
        )
      end

      it 'uses a plain anonymous connection when TLS is off and no bind DN is set' do
        ENV['LDAP_TLS'] = 'false'
        ENV['LDAP_PORT'] = '389'
        captured = capture_ldap_client
        described_class.for(user)

        expect(captured.first[:port]).to eq(389)
        expect(captured.first[:auth]).to eq({ method: :anonymous })
        expect(captured.first).not_to have_key(:encryption)
      end

      it 'serves a second lookup from the cache' do
        described_class.for(user)
        expect(ldap).not_to receive(:search)

        expect(described_class.for(user)).to eq(['Laser Users', 'Foo, Bar', 'Trainers', 'Hex,Name', 'Already A Name'])
      end

      it 'searches again after the cache expires' do
        calls = 0
        allow(ldap).to receive(:search) do |**_kwargs, &block|
          calls += 1
          block&.call(entry)
          true
        end

        described_class.for(user)
        travel described_class::DEFAULT_CACHE_SECONDS + 1 do
          described_class.for(user)
        end

        expect(calls).to eq(2)
      end

      it 'returns the cached groups when a later lookup fails' do
        described_class.for(user)
        allow(ldap).to receive(:search).and_raise(Net::LDAP::Error, 'connection refused')
        cache.clear
        allow(cache).to receive(:read).and_return(nil, ['Laser Users'])

        expect(Rails.logger).to receive(:error).with(/DirectoryGroups LDAP error: Net::LDAP::Error/)
        expect(described_class.for(user)).to eq(['Laser Users'])
      end

      it 'returns no groups when lookup fails and nothing is cached' do
        allow(ldap).to receive(:search).and_raise(Net::LDAP::Error, 'connection refused')

        expect(Rails.logger).to receive(:error).with(/connection refused/)
        expect(described_class.for(user)).to eq([])
      end

      it 'returns no groups when the directory rejects the search' do
        allow(ldap).to receive(:get_operation_result).and_return(double(code: 49, message: 'Invalid credentials'))

        expect(Rails.logger).to receive(:error).with(/Invalid credentials/)
        expect(described_class.for(user)).to eq([])
      end

      it 'returns no groups when the user has no directory entry' do
        allow(ldap).to receive(:search).and_return(true)
        expect(described_class.for(user)).to eq([])
      end

      it 'returns no groups when LDAP_BASE_DN is missing' do
        ENV.delete('LDAP_BASE_DN')
        expect(Rails.logger).to receive(:error).with(/LDAP_BASE_DN is not set/)
        expect(described_class.for(user)).to eq([])
      end

      it 'falls back to port 636 when LDAP_PORT is not a number' do
        ENV['LDAP_PORT'] = 'nope'
        captured = capture_ldap_client
        described_class.for(user)
        expect(captured.first[:port]).to eq(636)
      end
    end
  end

  describe '.members_of' do
    it 'returns nil when LDAP is off' do
      expect(Net::LDAP).not_to receive(:new)
      expect(described_class.members_of('Laser Users')).to be_nil
    end

    context 'when LDAP is on' do
      let(:group) { ldap_entry('cn=Laser Users,ou=groups,dc=example,dc=com', {}) }
      let(:ada) { ldap_entry('uid=ada,ou=people,dc=example,dc=com', 'mail' => ['Ada@Example.com']) }
      let(:grace) { ldap_entry('uid=grace,ou=people,dc=example,dc=com', 'mail' => ['grace@example.com', 'Ada@Example.com']) }

      before { enable_ldap }

      it 'returns the email addresses of people in the group' do
        allow(Net::LDAP).to receive(:new).and_return(ldap)
        allow(ldap).to receive(:get_operation_result).and_return(success)
        allow(ldap).to receive(:search) do |**kwargs, &block|
          if kwargs[:filter].to_s.start_with?('(cn=')
            block.call(group)
          else
            block.call(ada)
            block.call(grace)
          end
        end

        expect(described_class.members_of('Laser Users')).to eq(['Ada@Example.com', 'grace@example.com'])
      end

      it 'returns an empty list for a blank group name' do
        expect(Net::LDAP).not_to receive(:new)
        expect(described_class.members_of('  ')).to eq([])
      end

      it 'returns an empty list when the group does not exist' do
        stub_search([])
        expect(described_class.members_of('Missing')).to eq([])
      end

      it 'returns nil when the lookup fails and nothing is cached' do
        allow(Net::LDAP).to receive(:new).and_return(ldap)
        allow(ldap).to receive(:search).and_raise(Net::LDAP::Error, 'down')

        expect(Rails.logger).to receive(:error).with(/DirectoryGroups LDAP error/)
        expect(described_class.members_of('Laser Users')).to be_nil
      end

      it 'returns the cached emails when a later lookup fails' do
        cache.write('directory_groups/members/v1/Laser Users', ['ada@example.com'])
        allow(cache).to receive(:read).and_return(nil, ['ada@example.com'])
        allow(Net::LDAP).to receive(:new).and_return(ldap)
        allow(ldap).to receive(:search).and_raise(Net::LDAP::Error, 'down')

        expect(described_class.members_of('Laser Users')).to eq(['ada@example.com'])
      end
    end
  end
end
