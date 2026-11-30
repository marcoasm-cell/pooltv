class AddDrawPositionToEntries < ActiveRecord::Migration[8.1]
  def change
    # Place in the first round of an elimination bracket chosen before the
    # start (1 = home of the first fixture, 2 = its away, …); nil = drawn at start
    add_column :entries, :draw_position, :integer
  end
end
