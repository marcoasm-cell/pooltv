require "test_helper"

class TournamentTablesTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  def first_round(tour)
    tour.fixtures.where(round: 1).flat_map { |f| f.matches.reload.to_a }
  end

  test "no game is tied to a table; every chosen table suggests the next one" do
    t1, t2, other = table("A"), table("B"), table("C")
    tour = individual_tournament(8, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!

    matches = first_round(tour)
    assert matches.all? { |m| m.pool_table_id.nil? }
    assert_equal matches, t1.upcoming
    assert_equal matches, t2.upcoming
    assert_empty other.upcoming
  end

  test "a started game is no longer suggested, and finishing it ties nothing" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(8, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    first, second, third, = first_round(tour)

    first.start!(table: t1)
    assert_equal second, t2.upcoming.first
    second.start!(table: t2)
    2.times { second.score!("home") }

    assert_equal third, t2.upcoming.first
    assert_nil third.reload.pool_table_id
  end

  test "a game whose player is playing is left for last" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(4, format: "round_robin", pool_table_ids: [ t1.id, t2.id ])
    tour.start!

    playing = t1.upcoming.first
    playing.start!(table: t1)
    ids = playing.match_players.map(&:player_id)
    assert_empty t2.upcoming.first.match_players.map(&:player_id) & ids
    assert_equal 5, t2.upcoming.size
  end

  test "a match put on a table by hand comes first there and leaves the others" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(8, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    last = first_round(tour).last
    last.assign_to!(t2)

    assert_equal last, t2.upcoming.first
    assert_not_includes t1.upcoming, last
  end

  test "the same game cannot be started on two tables" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(4, format: "single_elimination", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    mine, theirs = t1.upcoming.first, t2.upcoming.first

    mine.start!(table: t1)
    assert_raises(Errors::InvalidState) { theirs.start!(table: t2) }
    assert_equal t1.id, mine.reload.pool_table_id
  end

  test "a start or a result taken back leaves the game without a table" do
    t1 = table("A")
    tour = individual_tournament(4, format: "single_elimination", pool_table_ids: [ t1.id ])
    tour.start!
    match = t1.upcoming.first

    match.start!(table: t1)
    match.unstart!
    assert_nil match.reload.pool_table_id
    assert_nil t1.reload.current_match
    assert_equal match, t1.upcoming.first

    match.start!(table: t1)
    match.score!("home")
    match.clear_result!
    assert_nil match.reload.pool_table_id
  end

  test "without tables, or on an inactive one, nothing is suggested" do
    t1, t2 = table("A"), table("B")
    t2.update!(active: false)
    individual_tournament(4, format: "round_robin").start!
    individual_tournament(4, format: "round_robin", pool_table_ids: [ t2.id ]).start!

    assert_empty t1.upcoming
    assert_empty t2.upcoming
  end

  test "tables chosen while running start suggesting, and stop when it ends" do
    tour = individual_tournament(4, format: "round_robin")
    tour.start!
    t1 = table("A")

    assert_broadcasts(t1.broadcast_stream, 1) { tour.update!(pool_table_ids: [ t1.id ]) }
    assert_equal 6, t1.upcoming.size
    tour.end_early!
    assert_empty t1.upcoming
  end

  test "the other tables hear that the suggested game started, not every point" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(4, format: "round_robin", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    match = t1.upcoming.first

    assert_broadcasts(t2.broadcast_stream, 1) { match.start!(table: t1) }
    assert_no_broadcasts(t2.broadcast_stream) { match.score!("home") }
  end

  test "a deleted table does not block the tournament" do
    t1, t2 = table("A"), table("B")
    tour = individual_tournament(2, format: "friendly", pool_table_ids: [ t1.id, t2.id ])
    tour.start!
    t2.destroy!

    play(tour.fixtures.first, "home", on: t1)
    assert_equal "finished", tour.reload.status
  end

  test "tables of another account are refused" do
    other = Account.create!(name: "Other").pool_tables.create!(name: "X")
    tour = account.tournaments.new(name: "Open", game_type: game_type, pool_table_ids: [ other.id ])

    assert_not tour.valid?
    assert tour.errors.key?(:pool_table_ids)
  end
end
