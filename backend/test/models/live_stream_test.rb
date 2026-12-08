require "test_helper"

class LiveStreamTest < ActiveSupport::TestCase
  def live(**attrs)
    account.live_streams.create!(name: "Live", youtube_video_id: "dQw4w9WgXcQ", **attrs)
  end

  test "offset_at is the second of the video, minus the delay" do
    start = Time.utc(2026, 12, 8, 20)
    l = live(started_at: start)
    assert_equal 0, l.offset_at(start)
    assert_equal 90, l.offset_at(start + 90.seconds)

    l.delay_seconds = 12
    assert_equal 78, l.offset_at(start + 90.seconds)
  end

  test "ready once started, until it ends" do
    l = live
    assert_not l.ready?
    l.started_at = 1.hour.ago
    assert l.ready?
    l.ended_at = Time.current
    assert_not l.ready?
  end

  test "a table moves from one live to another" do
    t1 = table("Mesa 1")
    t2 = table("Mesa 2")
    room = live(name: "Mesas 1 e 2")
    t1.update!(live_stream: room)
    t2.update!(live_stream: room)
    assert_equal [ t1, t2 ], room.pool_tables.order(:id).to_a

    own = live(name: "Mesa 2")
    t2.update!(live_stream: own)
    assert_equal [ t1 ], room.pool_tables.reload.to_a
    assert_equal [ t2 ], own.pool_tables.reload.to_a
  end

  test "tables of another club are refused" do
    other = Account.create!(name: "Outro").pool_tables.create!(name: "X")
    l = live
    assert_raises(ActiveRecord::RecordInvalid) { other.update!(live_stream: l) }

    other.update_column(:live_stream_id, l.id)
    assert_not l.reload.valid?
    assert l.errors.added?(:pool_tables, :other_account)
  end

  test "deleting a live leaves its tables without one and keeps the clips" do
    t1 = table
    l = live(started_at: 1.minute.ago)
    t1.update!(live_stream: l)
    m = account.matches.create!(game_type:, target: 3, pool_table: t1)
    clip = MatchClip.cut!(m)

    l.destroy!
    assert_nil t1.reload.live_stream_id
    assert_nil clip.reload.live_stream_id
    assert_equal "dQw4w9WgXcQ", clip.youtube_video_id
  end
end
