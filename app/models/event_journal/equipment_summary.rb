class EventJournal
  # Wording for an equipment or reservation row in the activity journal.
  class EquipmentSummary
    def initialize(journal)
      @journal = journal
    end

    def text
      case journal.action
      when 'created' then created
      when 'updated' then updated
      when 'archived' then "Archived #{name}"
      when 'out_of_service' then "Marked #{name} out of service"
      when 'back_in_service' then "Marked #{name} back in service"
      when 'cancelled' then "#{cancelled_verb} on #{name}#{member_clause}"
      when 'released' then "Released the rest of a reservation on #{name}"
      when 'access_revoked' then "Cancelled a reservation on #{name}#{member_clause} because access was revoked"
      else "#{journal.action.titleize} on #{name}"
      end
    end

    private

    attr_reader :journal

    def name
      journal.change_data&.dig('equipment').presence || journal.resource_calendar&.name || 'equipment'
    end

    def created
      return "Scheduled maintenance on #{name}#{member_clause}" if maintenance?
      return "Reserved #{name}#{member_clause}" if journal.calendar_block_id.present?

      "Added equipment #{name}"
    end

    def updated
      return "Updated a booking on #{name}#{member_clause}" if journal.calendar_block_id.present?

      fields = (journal.change_data || {}).except('equipment').keys
      return "Updated #{name}" if fields.empty?

      "Updated #{name} (#{fields.join(', ')})"
    end

    def cancelled_verb
      maintenance? ? 'Cancelled maintenance' : 'Cancelled a reservation'
    end

    def maintenance?
      journal.change_data&.dig('kind') == 'maintenance'
    end

    def member_clause
      member = journal.change_data&.dig('for_member')
      member.present? ? " for #{member}" : ''
    end
  end
end
