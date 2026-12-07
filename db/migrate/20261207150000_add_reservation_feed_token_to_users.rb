class AddReservationFeedTokenToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :reservation_feed_token, :string
    add_index :users, :reservation_feed_token, unique: true
  end
end
