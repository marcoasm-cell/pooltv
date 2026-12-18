class AddRefereeTokenToPoolTables < ActiveRecord::Migration[8.1]
  # The key of a table's public referee page (QR code on the scoring screen):
  # whoever has it can score the games of that table, without signing in
  def up
    add_column :pool_tables, :referee_token, :string
    select_values("SELECT id FROM pool_tables").each do |id|
      execute "UPDATE pool_tables SET referee_token = #{quote(SecureRandom.base58(32))} WHERE id = #{id.to_i}"
    end
    change_column_null :pool_tables, :referee_token, false
    add_index :pool_tables, :referee_token, unique: true
  end

  def down
    remove_column :pool_tables, :referee_token
  end
end
