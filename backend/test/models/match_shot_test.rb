require "test_helper"

class MatchShotTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  CORNERS = [ [ 0.05, 0.1 ], [ 0.45, 0.1 ], [ 0.45, 0.9 ], [ 0.05, 0.9 ] ].freeze

  setup do
    @table = table
    @live = account.live_streams.create!(name: "Live", youtube_video_id: "QWKH9s4dIPo", started_at: Time.utc(2026, 12, 9, 20), delay_seconds: 0)
    @table.update!(live_stream: @live)
  end

  def seen(at_seconds, balls = 1)
    t = @live.started_at + at_seconds
    MatchShot.from_live!(table: @table, live: @live, seen_from: t, seen_to: t + 3, moving_balls: balls)
  end

  test "calibration: 4 corners inside the frame, numbers kept as floats" do
    @table.update!(calibration: { corners: CORNERS.map { |pt| pt.map(&:to_s) }, table_cm: [ 224, 112 ], junk: 1 })
    assert @table.reload.calibrated?
    assert_equal CORNERS, @table.calibration["corners"]
    assert_equal [ 224.0, 112.0 ], @table.calibration["table_cm"]
    assert_not @table.calibration.key?("junk")

    assert_not @table.update(calibration: { corners: CORNERS.first(3) })
    assert_not @table.update(calibration: { corners: [ [ 1.2, 0 ], *CORNERS.drop(1) ] })
    assert_not @table.update(calibration: { corners: CORNERS, table_cm: [ 224, -1 ] })
    @table.update!(calibration: nil)
    assert_not @table.reload.calibrated?
  end

  test "live shots become seconds of the video, with the match on the table" do
    match = play_match
    shot = seen(125.5, 2)
    assert_equal 125.5, shot.start_seconds
    assert_equal 128.5, shot.end_seconds
    assert_equal match, shot.match
    assert_equal "QWKH9s4dIPo", shot.youtube_video_id
    assert_not shot.hidden
  end

  test "shots between a rack won and the next break are hidden" do
    match = play_match
    assert_not seen(60).hidden, "in the middle of the first rack"

    travel_to(@live.started_at + 100) { match.score!("home") }
    racking = seen(110)
    assert racking.hidden
    assert_equal "between_games", racking.hidden_reason

    assert_not seen(130, 7).hidden, "the break"
    assert_not seen(140).hidden, "after the break"
  end

  test "analysing asks the tracker in the background and keeps the paths" do
    shot = seen(10)
    assert_raises(Errors::InvalidState) { shot.analyse! }

    @table.update!(calibration: { corners: CORNERS })
    calls = []
    fake = Object.new
    fake.define_singleton_method(:analyse) do |video_id, start:, finish:, calibration:|
      calls << [ video_id, start, finish, calibration["corners"].size ]
      { "found" => true, "start" => 10.4, "end" => 12.9, "fps" => 30, "table_cm" => [ 224, 112 ],
        "balls" => [ { "id" => 1, "cue" => true, "points" => [ [ 10.4, 50, 50 ], [ 12.9, 150, 60 ] ] } ] }
    end
    Tracker.client_override = fake
    perform_enqueued_jobs { shot.analyse! }
    shot.reload
    assert_equal [ [ "QWKH9s4dIPo", 10.0, 13.0, 4 ] ], calls
    assert_equal "ready", shot.status
    assert_equal [ 10.4, 12.9 ], [ shot.start_seconds, shot.end_seconds ]
    assert_equal 1, shot.trajectory["balls"].size

    fake.define_singleton_method(:analyse) { |*, **| raise Errors::TrackerUnavailable, "down" }
    shot.update!(status: "detected")
    perform_enqueued_jobs { shot.analyse! }
    assert_equal [ "failed", "down" ], [ shot.reload.status, shot.error ]
  ensure
    Tracker.client_override = nil
  end

  test "a live's shots are analysed at once only while someone watches them" do
    @table.update!(calibration: { corners: CORNERS })
    with_cache do
      assert_no_enqueued_jobs { assert_equal "detected", seen(10).status }

      @live.watch_shots!
      shot = nil
      assert_enqueued_with(job: ShotAnalysisJob, args: ->(args) { args.first == shot.id && args.last == { auto: true } }) do
        shot = seen(20)
      end
      assert_equal "analysing", shot.status

      travel 2.minutes
      assert_not @live.shots_watched?, "the page stopped saying it is open"
      assert_no_enqueued_jobs { assert_equal "detected", seen(140).status }
    end
  end

  test "the hidden shots (racking between games) are not analysed at once" do
    @table.update!(calibration: { corners: CORNERS })
    match = play_match
    with_cache do
      @live.watch_shots!
      travel_to(@live.started_at + 100) { match.score!("home") }
      racking = nil
      assert_no_enqueued_jobs { racking = seen(110) }
      assert racking.hidden
      assert_equal "detected", racking.status
    end
  end

  test "an automatic analysis that waited too long is given up, a manual one is not" do
    @table.update!(calibration: { corners: CORNERS })
    shot = seen(10)
    calls = 0
    fake = Object.new
    fake.define_singleton_method(:analyse) do |*, **|
      calls += 1
      { "found" => true, "start" => 10, "end" => 13, "balls" => [ { "id" => 1, "points" => [] } ] }
    end
    Tracker.client_override = fake

    shot.update!(status: "analysing", created_at: 2.minutes.ago)
    ShotAnalysisJob.perform_now(shot.id, auto: true)
    assert_equal [ "detected", 0 ], [ shot.reload.status, calls ]

    shot.update!(status: "analysing")
    ShotAnalysisJob.perform_now(shot.id)
    assert_equal [ "ready", 1 ], [ shot.reload.status, calls ]
  ensure
    Tracker.client_override = nil
  end

  private

  # Rails.cache is a null store in the tests: the watching needs a real one
  def with_cache
    cache, Rails.cache = Rails.cache, ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rails.cache = cache
  end

  def play_match
    a, b = players(2)
    match = account.matches.create!(game_type: game_type, target: 5, pool_table: @table)
    match.match_players.create!(player: a, side: "home")
    match.match_players.create!(player: b, side: "away")
    travel_to(@live.started_at) { match.start!(table: @table, breaking_side: "home") }
    match
  end
end
