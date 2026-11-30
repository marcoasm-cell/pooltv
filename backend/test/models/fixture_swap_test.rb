require "test_helper"

class FixtureSwapTest < ActiveSupport::TestCase
  def round1(t)
    t.fixtures.reload.where(bracket: "winners", round: 1).order(:position).to_a
  end

  def names(f)
    [ f.home_entry&.player&.name, f.away_entry&.player&.name ]
  end

  test "swaps two entries between first-round fixtures" do
    t = individual_tournament(4, format: "single_elimination")
    t.start!
    a, b = round1(t) # 1 v 4, 2 v 3
    Fixture.swap!(a, "away", b, "away")

    a, b = round1(t)
    assert_equal [ "Player 1", "Player 3" ], names(a)
    assert_equal [ "Player 2", "Player 4" ], names(b)
    assert_equal %w[ready ready], [ a.status, b.status ]
    assert_equal [ "Player 3" ], a.matches.first.side_players("away").map(&:name)
  end

  test "swaps home and away within one fixture" do
    t = individual_tournament(2, format: "single_elimination")
    t.start!
    f = round1(t).first
    Fixture.swap!(f, "home", f, "away")
    assert_equal [ "Player 2", "Player 1" ], names(round1(t).first)
  end

  test "moving a bye takes back the walkover it gave" do
    t = individual_tournament(3, format: "single_elimination")
    t.start!
    a, b = round1(t) # 1 v bye (walkover), 2 v 3
    final = t.fixtures.find_by(round: 2)
    assert_equal "Player 1", final.home_entry.player.name

    Fixture.swap!(a, "away", b, "away") # 1 v 3, 2 v bye
    a, b = round1(t)
    assert_equal [ "ready", "finished" ], [ a.status, b.status ]
    assert_equal [ nil, "Player 2" ], names(final.reload)
    assert_equal "pending", final.status

    play(a, "home")
    assert_equal [ "Player 1", "Player 2" ], names(final.reload)
    assert_equal "ready", final.status
  end

  test "double elimination: a bye moved out of the losers bracket" do
    t = individual_tournament(6, format: "double_elimination")
    t.start!
    a, _, c, = round1(t) # 1 v bye, 4 v 5, 2 v bye, 3 v 6
    Fixture.swap!(a, "away", c, "home") # 1 v 2, bye v bye
    a, _, c, = round1(t)
    assert_equal "ready", a.status
    assert_equal "void", c.status

    50.times do
      f = t.fixtures.reload.find { |x| x.status == "ready" }
      break unless f

      play(f, "home")
    end
    assert_equal "finished", t.reload.status
  end

  test "refuses fixtures already started or fed into a played one" do
    t = individual_tournament(4, format: "single_elimination")
    t.start!
    a, b = round1(t)
    play(a, "home")
    assert_raises(Errors::InvalidState) { Fixture.swap!(a, "away", b, "away") }

    t2 = individual_tournament(3, format: "single_elimination")
    t2.start!
    a, b = round1(t2)
    b.matches.first.start!(table: table("Other"), breaking_side: "home")
    assert_raises(Errors::InvalidState) { Fixture.swap!(a, "away", b, "home") }
  end

  test "only first-round slots of an elimination bracket" do
    t = individual_tournament(4, format: "round_robin")
    t.start!
    f, g = t.fixtures.to_a
    assert_raises(Errors::InvalidState) { Fixture.swap!(f, "home", g, "home") }

    t = individual_tournament(4, format: "single_elimination")
    t.start!
    final = t.fixtures.find_by(round: 2)
    assert_raises(Errors::InvalidState) { Fixture.swap!(round1(t).first, "home", final, "home") }
  end
end
