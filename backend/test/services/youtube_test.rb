require "test_helper"

class YoutubeTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  # Answers what the test says is on air, and remembers what it was asked
  class FakeClient
    attr_accessor :feed_videos, :live
    attr_reader :asked

    def initialize
      @feed_videos = []
      @live = []
      @asked = []
    end

    def feed(_channel_id) = feed_videos.map { { id: _1, published: 1.hour.ago } }

    def live_videos(ids)
      @asked << ids
      live.select { ids.include?(_1[:id]) }
    end
  end

  setup do
    account.update!(youtube_channel_id: "UC#{"x" * 22}")
    @client = FakeClient.new
  end

  def check! = Youtube::LiveChecker.new(account, client: @client).check!
  def on_air(*videos) = (@client.feed_videos = videos.map(&:first)) && (@client.live = videos.map { |id, title| { id:, title:, started_at: 1.minute.ago } })

  test "reads the channel input" do
    id = "UC#{"a" * 22}"
    assert_equal [ :id, id ], Youtube::Client.parse_channel_input("https://www.youtube.com/channel/#{id}")
    assert_equal [ :handle, "@clube.bilhar" ], Youtube::Client.parse_channel_input("https://youtube.com/@clube.bilhar/streams")
    assert_equal [ :handle, "@clube" ], Youtube::Client.parse_channel_input(" @clube ")
    assert_equal [ :handle, "@clube" ], Youtube::Client.parse_channel_input("clube")
    assert_nil Youtube::Client.parse_channel_input("https://example.com/x y")
  end

  test "parses the feed and keeps only what is on air" do
    feed = Youtube::Client.parse_feed(file_fixture("youtube/feed.xml").read)
    assert_equal %w[live1 old1], feed.pluck(:id)
    assert_equal Time.utc(2026, 12, 8, 20), feed.first[:published]

    lives = Youtube::Client.parse_live_videos(JSON.parse(file_fixture("youtube/videos.json").read))
    assert_equal [ { id: "live1", title: "Mesa 1 - Torneio", started_at: Time.utc(2026, 12, 8, 20, 1) } ], lives
  end

  test "a stream goes to the table named in its title, as a whole word" do
    t1 = table("Mesa 1")
    t10 = table("Mesa 10")
    on_air([ "a", "MESA 10 · Final" ], [ "b", "Torneio - mesa 1" ])
    assert check!

    assert_equal "b", LiveStream.for_table(t1).video_id
    assert_equal "a", LiveStream.for_table(t10).video_id
  end

  test "the only stream that names no table shows on every table without its own" do
    t1 = table("Mesa 1")
    t2 = table("Mesa 2")
    on_air([ "room", "Noite de pool" ])
    check!
    assert_equal "room", LiveStream.for_table(t1).video_id
    assert_equal "room", LiveStream.for_table(t2).video_id

    # Two such streams: no way to know which is which, until one is picked by hand
    on_air([ "room", "Noite de pool" ], [ "other", "Outra câmara" ])
    check!
    assert_nil LiveStream.for_table(t1)
    account.live_streams.find_by!(video_id: "other").update!(pool_table: t2)
    assert_equal "other", LiveStream.for_table(t2).video_id
    assert_equal "room", LiveStream.for_table(t1).video_id
  end

  test "a stream that ends is removed and the tables are told" do
    t1 = table("Mesa 1")
    on_air([ "a", "Mesa 1" ])
    assert_broadcasts("table:#{t1.id}", 1) { check! }

    # Nothing changed: nothing is sent; a live one is asked about even when off the feed
    @client.feed_videos = []
    assert_no_broadcasts("table:#{t1.id}") { assert_not check! }
    assert_equal [ "a" ], @client.asked.last

    @client.live = []
    assert_broadcasts("table:#{t1.id}", 1) { assert check! }
    assert_nil LiveStream.for_table(t1)
    assert_equal 0, account.live_streams.count
  end

  test "old videos are not asked about, so a quiet channel costs no quota" do
    @client.define_singleton_method(:feed) { |_| [ { id: "old", published: 1.month.ago } ] }
    check!
    assert_equal [ [] ], @client.asked
    assert account.reload.youtube_checked_at
  end

  test "the job checks busy clubs every minute and quiet ones every 10" do
    original = ENV["YOUTUBE_API_KEY"]
    ENV["YOUTUBE_API_KEY"] = "test"
    on_air([ "a", "Mesa 1" ])
    YoutubeLiveJob.perform_now(client: @client)
    assert_equal 1, @client.asked.size

    account.update_columns(youtube_checked_at: 2.minutes.ago)
    YoutubeLiveJob.perform_now(client: @client) # on air: busy
    assert_equal 2, @client.asked.size

    @client.live = []
    account.update_columns(youtube_checked_at: 2.minutes.ago)
    YoutubeLiveJob.perform_now(client: @client)
    account.update_columns(youtube_checked_at: 2.minutes.ago)
    YoutubeLiveJob.perform_now(client: @client) # nothing on air, nothing played: waits
    assert_equal 3, @client.asked.size
  ensure
    ENV["YOUTUBE_API_KEY"] = original
  end
end
