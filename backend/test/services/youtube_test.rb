require "test_helper"

class YoutubeTest < ActiveSupport::TestCase
  ID = "dQw4w9WgXcQ".freeze

  def with_key(key)
    original = ENV["YOUTUBE_API_KEY"]
    ENV["YOUTUBE_API_KEY"] = key
    yield
  ensure
    ENV["YOUTUBE_API_KEY"] = original
  end

  test "finds the video id in every kind of link" do
    [
      "https://www.youtube.com/watch?v=#{ID}",
      "https://youtube.com/watch?feature=share&v=#{ID}&t=42s",
      "https://m.youtube.com/watch?v=#{ID}",
      "https://youtu.be/#{ID}?si=abc",
      "https://www.youtube.com/live/#{ID}?feature=shared",
      "https://www.youtube.com/shorts/#{ID}",
      "https://www.youtube.com/embed/#{ID}?start=10",
      "https://www.youtube-nocookie.com/embed/#{ID}",
      "youtube.com/live/#{ID}",
      " #{ID} "
    ].each { |url| assert_equal ID, Youtube::Client.video_id_from(url), url }
  end

  test "anything else has no video id" do
    [ nil, "", "abc", "https://example.com/watch?v=#{ID}", "https://www.youtube.com/@clube",
      "https://www.youtube.com/watch?v=short", "#{ID}x" ].each do |url|
      assert_nil Youtube::Client.video_id_from(url), url.inspect
    end
  end

  # Answers with a saved body instead of asking YouTube (nil: YouTube failed),
  # and remembers what it was asked
  class FakeClient < Youtube::Client
    attr_reader :asked

    def initialize(body) = @body = body

    private

    def get(uri)
      @asked = uri
      @body
    end
  end

  test "reads the start and end of a live" do
    body = {
      items: [ { id: ID, snippet: { title: "Mesas 1 e 2" },
                 liveStreamingDetails: { actualStartTime: "2026-12-08T20:01:00Z", actualEndTime: "2026-12-08T23:00:00Z" } } ]
    }.to_json
    client = FakeClient.new(body)
    with_key("secret") do
      details = client.live_details(ID)
      assert_equal({ title: "Mesas 1 e 2", actual_start_time: Time.utc(2026, 12, 8, 20, 1), actual_end_time: Time.utc(2026, 12, 8, 23) }, details)
    end
    assert_equal "www.googleapis.com", client.asked.host
    assert_equal "/youtube/v3/videos", client.asked.path
    assert_equal({ "part" => "snippet,liveStreamingDetails", "id" => ID, "key" => "secret" }, URI.decode_www_form(client.asked.query).to_h)
  end

  test "a live not on air yet has no times" do
    data = { "items" => [ { "snippet" => { "title" => "Logo à noite" }, "liveStreamingDetails" => { "scheduledStartTime" => "2026-12-09T20:00:00Z" } } ] }
    assert_equal({ title: "Logo à noite", actual_start_time: nil, actual_end_time: nil }, Youtube::Client.parse_live_details(data))
    assert_nil Youtube::Client.parse_live_details({ "items" => [] })
  end

  test "no key, or YouTube failing, is nil instead of an error" do
    client = FakeClient.new("{}")
    with_key(nil) do
      assert_not Youtube::Client.configured?
      assert_nil client.live_details(ID)
      assert_nil client.asked, "no request without a key"
    end
    with_key("secret") do
      assert_nil FakeClient.new(nil).live_details(ID)
      assert_nil FakeClient.new("<html>quota</html>").live_details(ID)
      assert_nil FakeClient.new({ items: [] }.to_json).live_details(ID)
    end
  end
end
