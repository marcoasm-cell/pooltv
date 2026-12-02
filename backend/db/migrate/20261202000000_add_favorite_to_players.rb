class AddFavoriteToPlayers < ActiveRecord::Migration[8.1]
  def change
    # Favourite players of the club come first in every list, marked with a star
    add_column :players, :favorite, :boolean, null: false, default: false
  end
end
