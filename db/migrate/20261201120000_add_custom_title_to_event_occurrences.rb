class AddCustomTitleToEventOccurrences < ActiveRecord::Migration[8.1]
  def change
    add_column :event_occurrences, :custom_title, :string
  end
end
