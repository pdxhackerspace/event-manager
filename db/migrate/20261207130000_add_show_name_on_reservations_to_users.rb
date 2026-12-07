class AddShowNameOnReservationsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :show_name_on_reservations, :boolean, null: false, default: false
  end
end
