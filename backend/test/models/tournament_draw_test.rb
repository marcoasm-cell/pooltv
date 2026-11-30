require "test_helper"

class TournamentDrawTest < ActiveSupport::TestCase
  def round1_names(t)
    t.fixtures.reload.where(bracket: "winners", round: 1).order(:position)
     .map { |f| [ f.home_entry&.player&.name, f.away_entry&.player&.name ] }
  end

  def at(t, position)
    t.entries.reload.find_by(draw_position: position)&.player&.name
  end

  test "draw keeps top seeds apart, like the start does" do
    t = individual_tournament(6, format: "single_elimination")
    t.draw!
    assert t.drawn?
    assert_equal [ "Player 1", nil, "Player 4", "Player 5", "Player 2", nil, "Player 3", "Player 6" ],
                 (1..8).map { |p| at(t, p) }
  end

  test "the start uses the saved draw, swaps included" do
    t = individual_tournament(6, format: "single_elimination")
    t.draw!
    t.swap_draw!(2, 3) # Player 4 moves next to Player 1, the bye goes to fixture 2
    t.swap_draw!(5, 8) # Player 6 takes Player 2's bye; Player 2 meets Player 3
    t.start!
    assert_equal [ [ "Player 1", "Player 4" ], [ nil, "Player 5" ], [ "Player 6", nil ], [ "Player 3", "Player 2" ] ],
                 round1_names(t)
    assert_equal 2, t.fixtures.where(bracket: "winners", round: 1, status: "finished").count
  end

  test "reset keeps the draw for the next start" do
    t = individual_tournament(4, format: "single_elimination")
    t.draw!
    t.swap_draw!(2, 4)
    t.start!
    t.reset!
    t.start!
    assert_equal [ [ "Player 1", "Player 3" ], [ "Player 2", "Player 4" ] ], round1_names(t)
  end

  test "changing entries, seeds or the format clears the draw" do
    t = individual_tournament(4, format: "single_elimination")
    t.draw!
    t.entries.create!(player: account.players.create!(name: "Late"))
    assert_not t.reload.drawn?

    t.draw!
    t.entries.order(:id).last.update!(seed: 9)
    assert_not t.reload.drawn?

    t.draw!
    t.entries.order(:id).last.destroy!
    assert_not t.reload.drawn?

    t.draw!
    t.update!(format: "double_elimination")
    assert_not t.reload.drawn?
  end

  test "only in draft and for elimination brackets" do
    t = individual_tournament(4, format: "round_robin")
    assert_raises(Errors::InvalidState) { t.draw! }

    t = individual_tournament(4, format: "single_elimination")
    assert_raises(Errors::InvalidState) { t.swap_draw!(1, 2) }
    t.draw!
    assert_raises(Errors::InvalidState) { t.swap_draw!(1, 5) }
    t.start!
    assert_raises(Errors::InvalidState) { t.draw! }
  end
end
