class AddResourceCalendarToEvents < ActiveRecord::Migration[8.1]
  def change
    add_reference :events, :resource_calendar, foreign_key: { on_delete: :nullify }, index: true
  end
end
