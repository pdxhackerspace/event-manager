class CreateCalendarBlocks < ActiveRecord::Migration[8.1]
  def up
    enable_extension 'btree_gist'

    create_table :calendar_blocks do |t|
      t.references :resource_calendar, null: false, foreign_key: true
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.datetime :starts_at, null: false
      t.datetime :ends_at, null: false
      t.string :status, null: false, default: 'active'
      t.text :note
      t.boolean :show_name
      t.references :cancelled_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.text :cancellation_reason
      t.timestamps
    end

    add_index :calendar_blocks, %i[resource_calendar_id user_id status],
              name: 'index_calendar_blocks_on_calendar_user_and_status'
    add_check_constraint :calendar_blocks, 'ends_at > starts_at', name: 'calendar_blocks_ends_after_start'
    add_check_constraint :calendar_blocks,
                         "kind IN ('reservation', 'maintenance')",
                         name: 'calendar_blocks_kind_check'
    add_check_constraint :calendar_blocks,
                         "status IN ('active', 'cancelled')",
                         name: 'calendar_blocks_status_check'

    execute <<~SQL.squish
      ALTER TABLE calendar_blocks
      ADD CONSTRAINT calendar_blocks_no_overlap
      EXCLUDE USING gist (
        resource_calendar_id WITH =,
        tsrange(starts_at, ends_at) WITH &&
      )
      WHERE (status = 'active')
    SQL
  end

  def down
    drop_table :calendar_blocks
  end
end
