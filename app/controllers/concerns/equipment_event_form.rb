module EquipmentEventForm
  extend ActiveSupport::Concern

  included do
    helper_method :equipment_form_choices
  end

  def equipment_form_choices(event)
    return [] unless equipment_editor?

    choices = ResourceCalendar.where(archived_at: nil).order(:group_name, :name).to_a
    choices.select! { |calendar| calendar.trainer?(current_user) } unless current_user.admin?
    current = event.resource_calendar
    choices << current if current && choices.none? { |calendar| calendar.id == current.id }
    choices
  end

  def equipment_editor?
    return false if current_user.blank?
    return true if current_user.admin?

    ResourceCalendar.where(archived_at: nil).any? { |calendar| calendar.trainer?(current_user) }
  end

  def filter_equipment_param(attrs)
    return attrs unless attrs.key?('resource_calendar_id')
    return attrs.except('resource_calendar_id') unless equipment_editor?
    return attrs if current_user.admin? || attrs['resource_calendar_id'].blank?

    calendar = ResourceCalendar.find_by(id: attrs['resource_calendar_id'])
    return attrs if calendar&.trainer?(current_user)

    attrs.except('resource_calendar_id')
  end
end
