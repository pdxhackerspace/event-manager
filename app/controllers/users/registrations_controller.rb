module Users
  class RegistrationsController < Devise::RegistrationsController
    protected

    def update_resource(resource, params)
      return super if resource.provider.blank?

      resource.update_without_password(params.except(:current_password))
    end
  end
end
