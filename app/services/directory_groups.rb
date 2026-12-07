class DirectoryGroups
  class Error < StandardError; end

  DEFAULT_PORT = 636
  # Documented filter placeholder. Not a Ruby format string: the token is replaced after LDAP escaping.
  EMAIL_PLACEHOLDER = '%{email}'.freeze # rubocop:disable Style/FormatStringToken
  DEFAULT_FILTER = "(mail=#{EMAIL_PLACEHOLDER})".freeze
  DEFAULT_GROUP_ATTRIBUTE = 'memberOf'.freeze
  DEFAULT_CACHE_SECONDS = 300
  CONNECT_TIMEOUT = 5

  class << self
    def for(user)
      return [] if user.nil?
      return snapshot(user) unless enabled?

      cached(user_cache_key(user), fallback: []) { group_names_for(user) }
    end

    def members_of(group_name)
      return nil unless enabled?

      name = group_name.to_s.strip
      return [] if name.blank?

      cached(members_cache_key(name), fallback: nil) { emails_for_group(name) }
    end

    def enabled?
      ENV['LDAP_HOST'].present?
    end

    private

    def snapshot(user)
      Array(user.directory_groups).filter_map { |name| name.to_s.strip.presence }.uniq
    end

    def cached(key, fallback:)
      cached_value = Rails.cache.read(key)
      return cached_value unless cached_value.nil?

      value = yield
      Rails.cache.write(key, value, expires_in: cache_seconds)
      value
    rescue StandardError => e
      log_error(e)
      recovered = Rails.cache.read(key)
      recovered.nil? ? fallback : recovered
    end

    def group_names_for(user)
      email = user.email.to_s.strip
      return [] if email.blank?

      with_ldap do |ldap|
        search(ldap, filter: user_filter(email), attributes: [group_attribute]).flat_map { |entry| group_names_from(entry) }.uniq
      end
    end

    def emails_for_group(group_name)
      with_ldap do |ldap|
        groups = search(ldap, filter: Net::LDAP::Filter.eq('cn', group_name), attributes: %w[dn])
        groups.flat_map { |group| emails_with_member_of(ldap, group.dn) }.uniq(&:downcase)
      end
    end

    def emails_with_member_of(ldap, group_dn)
      filter = Net::LDAP::Filter.eq('memberOf', group_dn.to_s)
      search(ldap, filter: filter, attributes: %w[mail]).flat_map { |entry| mail_values(entry) }
    end

    def mail_values(entry)
      Array(entry['mail']).filter_map { |mail| mail.to_s.strip.presence }
    end

    def group_names_from(entry)
      Array(entry[group_attribute]).filter_map { |value| group_name_from(value) }
    end

    def group_name_from(value)
      text = value.to_s.strip
      return if text.blank?
      return cn_from_dn(text) if text.include?('=')

      text
    end

    def cn_from_dn(distinguished_name)
      rdn = distinguished_name.split(/\s*(?<!\\),\s*/, 2).first.to_s
      attribute, raw_value = rdn.split('=', 2)
      return if attribute.nil? || raw_value.nil?
      return unless attribute.strip.casecmp('cn').zero?

      unescape_dn(raw_value.strip).presence
    end

    def unescape_dn(value)
      value.gsub(/\\([0-9a-fA-F]{2})/) { [::Regexp.last_match(1).hex].pack('C') }
           .gsub(/\\(.)/, '\1')
    end

    def with_ldap
      yield build_ldap
    end

    def search(ldap, filter:, attributes:)
      entries = []
      ldap.search(base: base_dn, filter: filter, attributes: attributes) { |entry| entries << entry }
      result = ldap.get_operation_result
      raise Error, "LDAP search failed (#{result&.code}): #{result&.message}" unless result&.code&.zero?

      entries
    end

    def build_ldap
      options = {
        host: ENV.fetch('LDAP_HOST'),
        port: ldap_port,
        auth: auth_options,
        connect_timeout: CONNECT_TIMEOUT
      }
      encryption = encryption_options
      options[:encryption] = encryption if encryption
      Net::LDAP.new(options)
    end

    def ldap_port
      Integer(ENV.fetch('LDAP_PORT', DEFAULT_PORT))
    rescue ArgumentError, TypeError
      DEFAULT_PORT
    end

    def auth_options
      username = ENV['LDAP_BIND_DN'].presence
      return { method: :anonymous } if username.blank?

      { method: :simple, username: username, password: ENV['LDAP_BIND_PASSWORD'].to_s }
    end

    def encryption_options
      return unless tls?

      { method: :simple_tls, tls_options: { verify_mode: OpenSSL::SSL::VERIFY_PEER } }
    end

    def tls?
      raw = ENV.fetch('LDAP_TLS', 'true').to_s.strip
      return true if raw.blank?

      %w[0 false no off].exclude?(raw.downcase)
    end

    def user_filter(email)
      template = ENV['LDAP_USER_FILTER'].presence || DEFAULT_FILTER
      # Block form so a replacement like `\2A` is literal. String replacement would treat `\2` as a backreference.
      escaped = Net::LDAP::Filter.escape(email)
      Net::LDAP::Filter.construct(template.gsub(EMAIL_PLACEHOLDER) { escaped })
    end

    def group_attribute
      ENV['LDAP_GROUP_ATTRIBUTE'].presence || DEFAULT_GROUP_ATTRIBUTE
    end

    def base_dn
      base = ENV['LDAP_BASE_DN'].to_s.strip
      raise Error, 'LDAP_BASE_DN is not set' if base.blank?

      base
    end

    def cache_seconds
      seconds = Integer(ENV.fetch('LDAP_CACHE_SECONDS', DEFAULT_CACHE_SECONDS))
      seconds.positive? ? seconds : DEFAULT_CACHE_SECONDS
    rescue ArgumentError, TypeError
      DEFAULT_CACHE_SECONDS
    end

    def user_cache_key(user)
      "directory_groups/user/v1/#{user.id}/#{user.email}"
    end

    def members_cache_key(group_name)
      "directory_groups/members/v1/#{group_name}"
    end

    def log_error(error)
      Rails.logger.error("DirectoryGroups LDAP error: #{error.class}: #{error.message}")
    end
  end
end
