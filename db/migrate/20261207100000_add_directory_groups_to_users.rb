class AddDirectoryGroupsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :directory_groups, :string, array: true, null: false, default: []
  end
end
