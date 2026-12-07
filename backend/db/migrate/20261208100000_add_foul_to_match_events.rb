class AddFoulToMatchEvents < ActiveRecord::Migration[8.1]
  def change
    # Snooker: frame points given to the opponent for a foul (no ball potted)
    add_column :match_events, :foul, :boolean, null: false, default: false
  end
end
