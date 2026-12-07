class ResourceCalendarPolicy < ApplicationPolicy
  def index?
    true
  end

  def show?
    return true unless record.members_only?

    user.present?
  end

  def create?
    user.present? && user.admin?
  end

  def update?
    user&.admin? && !record.archived?
  end

  def destroy?
    user.present? && user.admin?
  end

  def archive?
    user&.admin? && !record.archived?
  end

  def set_out_of_service?
    user.present? && record.trainer?(user) && !record.archived?
  end

  class Scope < Scope
    def resolve
      relation = scope.visible_index
      relation = relation.where(archived_at: nil) unless user&.admin?
      return relation if user.present?

      relation.where(visibility: 'public')
    end
  end
end
