class AddRsvpEmailsEnabledToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :rsvp_emails_enabled, :boolean, null: false, default: true
    remove_column :event_hosts, :notify_on_rsvp, :boolean, null: false, default: false
  end
end
