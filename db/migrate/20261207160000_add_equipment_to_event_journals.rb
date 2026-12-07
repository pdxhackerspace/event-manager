class AddEquipmentToEventJournals < ActiveRecord::Migration[8.1]
  def change
    change_column_null :event_journals, :event_id, true
    add_reference :event_journals, :resource_calendar, foreign_key: { on_delete: :nullify }, index: true
    add_column :event_journals, :calendar_block_id, :bigint
    add_index :event_journals, :calendar_block_id
  end
end
