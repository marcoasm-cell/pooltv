require "test_helper"

class MatchTest < ActiveSupport::TestCase
  def quick_match(key: "9_ball", target: 3)
    p1, p2 = players(2)
    m = account.matches.create!(game_type: game_type(key), target:)
    m.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    m
  end

  test "racks alternate the break and finish at the target" do
    m = quick_match
    t = table
    m.start!(table: t, breaking_side: "home")
    assert_equal m, t.reload.current_match
    m.score!("home")
    assert_equal "away", m.breaking_side
    m.score!("away")
    m.score!("home")
    m.score!("home")
    assert m.finished?
    assert_equal "home", m.winner_side
    assert_equal [ 3, 1 ], [ m.home_score, m.away_score ]
  end

  test "undo reopens a finished match and restores the breaker" do
    m = quick_match(target: 1)
    m.start!(table: table, breaking_side: "away")
    m.score!("away")
    assert m.finished?
    m.undo!
    assert m.live?
    assert_equal 0, m.away_score
    assert_equal "away", m.breaking_side
    assert_raises(Errors::InvalidState) { m.undo! }
  end

  test "unstart takes a start back before anything is scored" do
    m = quick_match
    t = table
    m.start!(table: t, breaking_side: "home")
    m.unstart!
    assert m.scheduled?
    assert_nil m.started_at
    assert_nil t.reload.current_match
    assert_equal m, t.queue.first
    m.start!(table: t, breaking_side: "away")
    m.score!("home")
    assert_raises(Errors::InvalidState) { m.unstart! }
    m.undo!
    m.unstart!
    assert m.scheduled?
  end

  test "points games take negative points for fouls" do
    m = quick_match(key: "straight_pool", target: 100)
    m.start!(table: table, breaking_side: "home")
    m.score!("home", points: 14)
    m.score!("home", points: -1)
    assert_equal 13, m.home_score
    m.score!("away", points: 100)
    assert m.finished?
  end

  test "snooker adds frame points apart and a frame won starts the next from zero" do
    m = quick_match(key: "snooker", target: 2)
    m.start!(table: table, breaking_side: "home")
    m.score!("home", points: 7, frame: true)
    m.score!("away", points: 4, frame: true)
    assert_equal [ 0, 0 ], [ m.home_score, m.away_score ]
    assert_equal [ 7, 4 ], [ m.home_frame_points, m.away_frame_points ]

    m.score!("home", points: 5) # a frame is one, whatever the points
    assert_equal [ 1, 0 ], [ m.home_score, m.away_score ]
    assert_equal [ 0, 0 ], [ m.home_frame_points, m.away_frame_points ]

    m.undo! # the frame again, with its points
    assert_equal [ 0, 0 ], [ m.home_score, m.away_score ]
    assert_equal [ 7, 4 ], [ m.home_frame_points, m.away_frame_points ]
    m.undo!
    assert_equal [ 7, 0 ], [ m.home_frame_points, m.away_frame_points ]

    m.score!("home")
    m.score!("home")
    assert m.finished?
    assert_equal "home", m.winner_side
  end

  test "snooker points remaining follow the reds chosen and the balls potted" do
    m = quick_match(key: "snooker", target: 2)
    m.start!(table: table, breaking_side: "home", reds: 6)
    assert_equal 6, m.reds
    assert_equal 6 * 8 + 27, m.points_remaining

    m.score!("home", points: 1, frame: true)
    m.score!("home", points: 7, frame: true) # a colour after a red goes back on
    assert_equal 5 * 8 + 27, m.points_remaining
    4.times { m.score!("home", points: 1, frame: true) }
    m.score!("home", points: 4, foul: true) # a foul by home: 4 to away
    assert_equal 4, m.away_frame_points
    assert_equal 8 + 27, m.points_remaining
    m.score!("home", points: 1, frame: true) # the last red: a colour still to come
    assert_equal 7 + 27, m.points_remaining
    m.score!("home", points: 5, frame: true)
    assert_equal 27, m.points_remaining
    m.score!("home", points: 2, frame: true)
    m.score!("home", points: 3, frame: true)
    assert_equal 22, m.points_remaining
    m.undo!
    assert_equal 25, m.points_remaining

    m.score!("home") # frame won: a full table again
    assert_equal 6 * 8 + 27, m.points_remaining
    m.undo!
    assert_equal 25, m.points_remaining
  end

  test "snooker fouls go to the opponent and take no ball off the table" do
    m = quick_match(key: "snooker", target: 2)
    m.start!(table: table, breaking_side: "home", reds: 6)
    6.times { m.score!("home", points: 1, frame: true) }
    m.score!("home", points: 7, frame: true) # the colour after the last red
    assert_equal 27, m.points_remaining

    m.score!("away", points: 4, foul: true) # worth 4 to home
    m.score!("home", points: 4, foul: true) # worth 4 to away
    assert_equal 27, m.points_remaining
    assert_equal [ 6 + 7 + 4, 4 ], [ m.home_frame_points, m.away_frame_points ]
    m.score!("home", points: 2, frame: true) # a foul does not take the yellow
    assert_equal 25, m.points_remaining

    m.undo!
    m.undo!
    assert_equal [ 17, 0 ], [ m.home_frame_points, m.away_frame_points ]
    assert_raises(ArgumentError) { m.score!("home", points: 3, foul: true) }
  end

  test "snooker reds must be a known variant" do
    m = quick_match(key: "snooker", target: 2)
    assert_raises(ActiveRecord::RecordInvalid) { m.start!(table: table, breaking_side: "home", reds: 7) }
  end

  test "frame points only in frames games" do
    m = quick_match
    m.start!(table: table, breaking_side: "home")
    assert_raises(ArgumentError) { m.score!("home", points: 3, frame: true) }
  end

  test "a match needs its lineup and a free table" do
    p1, p2 = players(2)
    t = table
    m = account.matches.create!(game_type: game_type, target: 3)
    assert_raises(Errors::InvalidState) { m.start!(table: t) }
    m.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    m.start!(table: t)
    other = account.matches.create!(game_type: game_type, target: 3)
    other.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    assert_raises(Errors::InvalidState) { other.start!(table: t) }
  end

  test "a player cannot be live on two tables" do
    p1, p2, p3 = players(3)
    first = account.matches.create!(game_type: game_type, target: 3)
    first.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    first.start!(table: table("A"))
    second = account.matches.create!(game_type: game_type, target: 3)
    second.set_lineup!(home: [ p3.id ], away: [ p1.id ])
    error = assert_raises(Errors::InvalidState) { second.start!(table: table("B")) }
    assert_match "Player 1 já está a jogar na A", error.message
  end

  test "undo after the next round started is refused" do
    t = individual_tournament(4, format: "single_elimination", target: 1)
    t.start!
    semis = t.fixtures.where(round: 1).to_a
    m1 = play(semis[0], "home")
    play(semis[1], "home")
    final = t.fixtures.find_by(round: 2)
    final.matches.first.start!(table: table("Final"), breaking_side: "home")
    assert_raises(Errors::InvalidState) { m1.reload.undo! }
  end

  test "undo before the next round takes the winner back" do
    t = individual_tournament(4, format: "single_elimination", target: 1)
    t.start!
    semi = t.fixtures.find_by(round: 1, position: 1)
    m = play(semi, "home")
    final = t.fixtures.find_by(round: 2)
    assert final.home_entry
    m.reload.undo!
    assert_nil final.reload.home_entry
    assert_equal "live", semi.reload.status
  end

  test "a result set by hand finishes an unplayed game and moves the winner on" do
    t = individual_tournament(4, format: "single_elimination", target: 3)
    t.start!
    semi = t.fixtures.find_by(round: 1, position: 1)
    m = semi.matches.first
    m.set_result!(home_score: 1, away_score: 3)
    assert m.finished?
    assert_equal "away", m.winner_side
    assert_equal "finished", semi.reload.status
    assert_equal [ 1, 3 ], [ semi.home_score, semi.away_score ]
    assert_equal semi.away_entry, t.fixtures.find_by(round: 2).home_entry
    assert_raises(ArgumentError) { m.reload.set_result!(home_score: 2, away_score: 2) }
    assert_raises(ArgumentError) { m.reload.set_result!(home_score: -1, away_score: 3) }
  end

  test "correcting a result changes the winner sent on, until the next round starts" do
    t = individual_tournament(4, format: "single_elimination", target: 2)
    t.start!
    semis = t.fixtures.where(round: 1).order(:position).to_a
    m1 = play(semis[0], "home")
    final = t.fixtures.find_by(round: 2)
    assert_equal semis[0].home_entry, final.home_entry

    m1.reload.set_result!(home_score: 0, away_score: 2)
    assert_equal semis[0].away_entry, final.reload.home_entry
    assert_equal "away", m1.winner_side
    assert_raises(Errors::InvalidState) { m1.reload.undo! } # scoreboard history is gone

    play(semis[1], "home")
    final.reload.matches.first.start!(table: table("Final"), breaking_side: "home")
    assert_raises(Errors::InvalidState) { m1.reload.set_result!(home_score: 2, away_score: 1) }
  end

  test "clearing a result lets the game be played again, until the next round starts" do
    t = individual_tournament(4, format: "single_elimination", target: 2)
    t.start!
    semis = t.fixtures.where(round: 1).order(:position).to_a
    m1 = play(semis[0], "home")
    final = t.fixtures.find_by(round: 2)
    assert_equal semis[0].home_entry, final.home_entry

    m1.reload.clear_result!
    assert m1.scheduled?
    assert_nil m1.winner_side
    assert_equal [ 0, 0 ], [ m1.home_score, m1.away_score ]
    assert_equal "ready", semis[0].reload.status
    assert_nil final.reload.home_entry
    assert_raises(Errors::InvalidState) { m1.reload.clear_result! } # nothing to clear

    m1 = play(semis[0], "away", on: table("Again"))
    assert_equal semis[0].away_entry, final.reload.home_entry
    play(semis[1], "home")
    final.reload.matches.first.start!(table: table("Final"), breaking_side: "home")
    assert_raises(Errors::InvalidState) { m1.reload.clear_result! }
  end

  test "a result set by hand can change who played" do
    p1, p2, p3 = players(3)
    m = account.matches.create!(game_type: game_type, target: 3)
    m.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    m.start!(table: table, breaking_side: "home")
    m.score!("home")
    m.set_result!(home_score: 3, away_score: 2, away: [ p3.id ])
    assert m.finished?
    assert_equal [ p3 ], m.side_players("away")
    assert_equal [ p1 ], m.side_players("home")
  end
end
