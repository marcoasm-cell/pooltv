class AddRedsToMatches < ActiveRecord::Migration[8.1]
  def change
    # Snooker: red balls racked at the start of each frame (15, 10 or 6)
    add_column :matches, :reds, :integer, null: false, default: 15
  end
end
