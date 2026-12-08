require "test_helper"

class MatchClipTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 20)

  def live(name = "Live", video = "dQw4w9WgXcQ", **attrs)
    account.live_streams.create!({ name:, youtube_video_id: video, started_at: START }.merge(attrs))
  end

  # A match being played on the table
  def live_match(t, target: 5)
    p1, p2 = account.players.create!(name: "A #{t.id}"), account.players.create!(name: "B #{t.id}")
    m = account.matches.create!(game_type:, target:)
    m.set_lineup!(home: [ p1.id ], away: [ p2.id ])
    m.start!(table: t, breaking_side: "home")
    m
  end

  test "validations" do
    m = account.matches.create!(game_type:, target: 3)
    clip = m.match_clips.new(youtube_video_id: "dQw4w9WgXcQ", start_seconds: 10, end_seconds: 40)
    assert clip.valid?

    clip.start_seconds = -1
    assert_not clip.valid?
    clip.start_seconds = 40
    assert_not clip.valid?
    assert clip.errors.include?(:end_seconds)
    clip.start_seconds = 10
    clip.youtube_video_id = ""
    assert_not clip.valid?
    clip.youtube_video_id = "dQw4w9WgXcQ"
    clip.source = "magic"
    assert_not clip.valid?
  end

  test "a clip is the stretch before and after now, in the live of the table" do
    t = table
    t.update!(live_stream: live(delay_seconds: 10))
    m = live_match(t)

    travel_to START + 10.minutes do
      clip = MatchClip.cut!(m)
      # 600 s into the room is 590 s into the video, the live being 10 s behind
      assert_equal [ 560, 595 ], [ clip.start_seconds, clip.end_seconds ]
      assert_equal "dQw4w9WgXcQ", clip.youtube_video_id
      assert_equal "manual", clip.source

      clip = MatchClip.cut!(m, before: 60, after: 0)
      assert_equal [ 530, 590 ], [ clip.start_seconds, clip.end_seconds ]
    end

    # Never before the start of the video
    travel_to START + 15.seconds do
      clip = MatchClip.cut!(m)
      assert_equal [ 0, 10 ], [ clip.start_seconds, clip.end_seconds ]
    end
  end

  test "two tables on the same live cut the same video" do
    room = live("Mesas 1 e 2")
    t1, t2 = table("Mesa 1"), table("Mesa 2")
    [ t1, t2 ].each { _1.update!(live_stream: room) }

    travel_to START + 1.hour do
      c1 = MatchClip.cut!(live_match(t1))
      c2 = MatchClip.cut!(live_match(t2))
      assert_equal [ room.youtube_video_id ] * 2, [ c1.youtube_video_id, c2.youtube_video_id ]
      assert_equal [ 3570, 3605 ], [ c2.start_seconds, c2.end_seconds ]
      assert_equal [ room, room ], [ c1.live_stream, c2.live_stream ]
    end
  end

  test "two tables on lives of their own cut their own video" do
    t1, t2 = table("Mesa 1"), table("Mesa 2")
    t1.update!(live_stream: live("Mesa 1", "aaaaaaaaaaa"))
    t2.update!(live_stream: live("Mesa 2", "bbbbbbbbbbb", started_at: START + 30.minutes))

    travel_to START + 1.hour do
      c1 = MatchClip.cut!(live_match(t1))
      c2 = MatchClip.cut!(live_match(t2))
      assert_equal [ "aaaaaaaaaaa", 3570, 3605 ], [ c1.youtube_video_id, c1.start_seconds, c1.end_seconds ]
      assert_equal [ "bbbbbbbbbbb", 1770, 1805 ], [ c2.youtube_video_id, c2.start_seconds, c2.end_seconds ]
    end
  end

  test "no clip without a live, or with one not started or ended" do
    t = table
    m = live_match(t)
    assert_raises(Errors::InvalidState) { MatchClip.cut!(m) }

    l = live(started_at: nil)
    t.update!(live_stream: l)
    assert_raises(Errors::InvalidState) { MatchClip.cut!(m.reload) }

    l.update!(started_at: START, ended_at: START + 2.hours)
    assert_raises(Errors::InvalidState) { MatchClip.cut!(m.reload) }
  end

  test "auto clips: a rack won makes a clip and undoing it takes it away" do
    account.update!(overlay_settings: { "auto_clips" => true })
    t = table
    t.update!(live_stream: live)
    m = live_match(t)

    travel_to START + 5.minutes do
      m.score!("home")
      m.score!("away")
    end
    clips = m.match_clips.reload.sort_by(&:id)
    assert_equal [ "Rack 1", "Rack 2" ], clips.map(&:title)
    assert_equal %w[auto auto], clips.map(&:source)
    assert_equal [ 275, 305 ], [ clips.first.start_seconds, clips.first.end_seconds ]
    assert_equal m.match_events.active.to_a, clips.map(&:match_event)

    m.undo!
    assert_equal [ "Rack 1" ], m.match_clips.reload.map(&:title)
    # A clip saved by hand stays
    travel_to(START + 6.minutes) { MatchClip.cut!(m) }
    m.undo!
    assert_equal %w[manual], m.match_clips.reload.map(&:source)
  end

  test "auto clips are off unless the club turns them on" do
    t = table
    t.update!(live_stream: live)
    m = live_match(t)
    travel_to(START + 5.minutes) { m.score!("home") }
    assert_empty m.match_clips.reload

    # On, but no ready live: the score goes on without a clip
    account.update!(overlay_settings: { "auto_clips" => true })
    t.live_stream.update!(ended_at: START + 1.minute)
    travel_to(START + 6.minutes) { m.reload.score!("home") }
    assert_equal 2, m.home_score
    assert_empty m.match_clips.reload
  end
end
