require "test_helper"

class TournamentTablesTest < ActiveSupport::TestCase
  test "only free tables get a match, the rest wait without a table" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(8, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!

    matches = tour.fixtures.where(round: 1).flat_map(&:matches)
    assert_equal [ t1.id, t2.id, nil, nil ], matches.map(&:pool_table_id)
  end

  test "a finished match frees its table for the next match" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(8, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    first, second, third, = tour.fixtures.where(round: 1).to_a

    play(second, "home", on: t2)

    assert_equal t2.id, third.matches.reload.first.pool_table_id
    assert_equal t1.id, first.matches.reload.first.pool_table_id
  end

  test "a match that becomes ready goes to the first free table" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(4, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    first, second = tour.fixtures.where(round: 1).to_a

    play(second, "home", on: t2)
    play(first, "home", on: t1)

    final = tour.fixtures.find_by(round: 2).matches.first
    assert_equal t1.id, final.pool_table_id
  end

  test "a player is not given two tables at once" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(3, format: "round_robin", pool_table_ids: [ t1.id, t2.id ])
    tour.start!

    placed = tour.fixtures.flat_map(&:matches).select(&:pool_table_id)
    assert_equal 1, placed.size
  end

  test "without tables nothing is assigned" do
    tour = individual_tournament(4, format: "round_robin")
    tour.start!

    assert tour.fixtures.flat_map(&:matches).all? { |m| m.pool_table_id.nil? }
  end

  test "inactive tables are skipped" do
    t1, t2 = table("A"), table("B")
    t2.update!(active: false)
    tour = individual_tournament(4, format: "round_robin", pool_table_ids: [ t1.id, t2.id ])
    tour.start!

    assert_equal [ t1.id ], tour.fixtures.flat_map(&:matches).filter_map(&:pool_table_id)
  end

  test "tables of another account are refused" do
    other = Account.create!(name: "Other").pool_tables.create!(name: "X")
    tour = account.tournaments.new(name: "Open", game_type: game_type, pool_table_ids: [ other.id ])

    assert_not tour.valid?
    assert tour.errors.key?(:pool_table_ids)
  end

  test "unplaced matches get a table once tables are chosen" do
    tour = individual_tournament(4, format: "round_robin")
    tour.start!
    t1 = table("A")

    tour.update!(pool_table_ids: [ t1.id ])
    tour.auto_assign_unplaced!

    assert_equal [ t1.id ], tour.fixtures.flat_map { |f| f.matches.reload }.filter_map(&:pool_table_id)
  end
end
