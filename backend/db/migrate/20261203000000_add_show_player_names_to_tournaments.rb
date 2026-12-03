class AddShowPlayerNamesToTournaments < ActiveRecord::Migration[8.1]
  def change
    # Team matches: whether the overlays show who plays each game and its score,
    # or only the teams and the team score
    add_column :tournaments, :show_player_names, :boolean, null: false, default: false
  end
end
