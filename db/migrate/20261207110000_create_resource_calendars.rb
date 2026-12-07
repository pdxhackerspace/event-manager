class CreateResourceCalendars < ActiveRecord::Migration[8.1]
  def change
    create_table :resource_calendars do |t|
      t.string :name, null: false
      t.string :slug, null: false
      t.text :description
      t.string :group_name
      t.references :location, foreign_key: { on_delete: :nullify }
      t.string :location_blocking, null: false, default: 'none'
      t.string :user_groups, array: true, null: false, default: []
      t.string :trainer_groups, array: true, null: false, default: []
      t.boolean :require_all_user_groups, null: false, default: false
      t.string :visibility, null: false, default: 'public'
      t.integer :slot_minutes, null: false, default: 30
      t.integer :max_duration_minutes
      t.integer :max_advance_days
      t.integer :max_open_reservations
      t.datetime :out_of_service_since
      t.text :out_of_service_note
      t.datetime :archived_at
      t.timestamps
    end

    add_index :resource_calendars, :name, unique: true
    add_index :resource_calendars, :slug, unique: true
    add_index :resource_calendars, :group_name
    add_index :resource_calendars, %i[visibility archived_at]

    add_check_constraint :resource_calendars,
                         "visibility IN ('public', 'members')",
                         name: 'resource_calendars_visibility_check'
    add_check_constraint :resource_calendars,
                         "location_blocking IN ('none', 'busy_only', 'all')",
                         name: 'resource_calendars_location_blocking_check'
    add_check_constraint :resource_calendars,
                         'slot_minutes > 0 AND (max_duration_minutes IS NULL OR max_duration_minutes > 0) AND ' \
                         '(max_advance_days IS NULL OR max_advance_days > 0) AND ' \
                         '(max_open_reservations IS NULL OR max_open_reservations > 0)',
                         name: 'resource_calendars_limits_check'
  end
end
