class AddShotClockToPoolTables < ActiveRecord::Migration[8.1]
  def change
    add_column :pool_tables, :shot_clock, :jsonb, default: {}, null: false
  end
end
