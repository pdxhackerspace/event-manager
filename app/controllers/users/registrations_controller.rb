module Users
  class RegistrationsController < Devise::RegistrationsController
    OAUTH_ACCOUNT_KEYS = %i[
      name
      email_reminders_enabled
      favorite_emails_enabled
      rsvp_emails_enabled
      show_name_on_reservations
    ].freeze

    protected

    def update_resource(resource, params)
      return super if resource.provider.blank?

      resource.update_without_password(params.slice(*OAUTH_ACCOUNT_KEYS))
    end
  end
end
