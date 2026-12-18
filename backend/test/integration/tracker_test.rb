require "test_helper"

class TrackerTest < ActionDispatch::IntegrationTest
  CORNERS = [ [ 0.05, 0.1 ], [ 0.45, 0.1 ], [ 0.45, 0.9 ], [ 0.05, 0.9 ] ].freeze

  class FakeClient
    attr_reader :scans

    def initialize = @scans = []
    def snapshot(_video_id, at:) = "JPEG#{at}"
    def corners(_video_id, at:, roi:) = CORNERS
    def scan(**args) = @scans << args
  end

  def json = JSON.parse(response.body)

  setup do
    @club = Account.create!(name: "Clube")
    @club.users.create!(name: "Dono", email: "dono@example.com", password: "secret123", role: "owner")
    @club.users.create!(name: "Mesa", email: "mesa@example.com", password: "secret123", role: "scorer")
    @auth = login("dono@example.com")
    @t1 = @club.pool_tables.create!(name: "Mesa 1")
    @t2 = @club.pool_tables.create!(name: "Mesa 2")
    @live = @club.live_streams.create!(name: "Live", youtube_video_id: "QWKH9s4dIPo", started_at: 1.hour.ago, pool_tables: [ @t1, @t2 ])
    @token = ENV["TRACKER_TOKEN"]
    ENV["TRACKER_TOKEN"] = "segredo"
    @fake = Tracker.client_override = FakeClient.new
  end

  teardown do
    ENV["TRACKER_TOKEN"] = @token
    Tracker.client_override = nil
  end

  def login(email)
    post "/api/login", params: { email:, password: "secret123" }
    { "Authorization" => "Bearer #{json["token"]}" }
  end

  def tracker = { "Authorization" => "Bearer segredo" }

  test "managers calibrate a table" do
    patch "/api/pool_tables/#{@t1.id}", params: { calibration: { corners: CORNERS, video_id: "QWKH9s4dIPo", at: 760 } }, headers: @auth, as: :json
    assert_response :success
    assert_equal CORNERS, json["calibration"]["corners"]
    assert_equal "QWKH9s4dIPo", json["live_stream"]["youtube_video_id"]

    patch "/api/pool_tables/#{@t1.id}", params: { calibration: { corners: [ [ 2, 2 ] ] } }, headers: @auth, as: :json
    assert_response :unprocessable_content

    get "/api/tracker/snapshot", params: { video_id: "https://www.youtube.com/watch?v=QWKH9s4dIPo", at: 760 }, headers: @auth
    assert_response :success
    assert_equal "image/jpeg", response.media_type
    assert_equal "JPEG760.0", response.body

    post "/api/tracker/corners", params: { video_id: "QWKH9s4dIPo", roi: [ 0, 0, 0.5, 1 ] }, headers: @auth, as: :json
    assert_equal CORNERS, json["corners"]

    get "/api/tracker/snapshot", params: { video_id: "QWKH9s4dIPo" }, headers: login("mesa@example.com")
    assert_response :forbidden
  end

  test "the tracker off answers 502" do
    Tracker.client_override = nil
    ENV["TRACKER_TOKEN"] = ""
    get "/api/tracker/snapshot", params: { video_id: "QWKH9s4dIPo" }, headers: @auth
    assert_response :bad_gateway
    assert_match "TRACKER_TOKEN", json["error"]
  end

  test "internal API: the tracker's key only" do
    get "/api/internal/tracker/watch"
    assert_response :unauthorized
    get "/api/internal/tracker/watch", headers: { "Authorization" => "Bearer errado" }
    assert_response :unauthorized
    get "/api/internal/tracker/watch", headers: @auth
    assert_response :unauthorized
    ENV["TRACKER_TOKEN"] = ""
    get "/api/internal/tracker/watch", headers: { "Authorization" => "Bearer " }
    assert_response :unauthorized
  end

  test "the tracker watches the calibrated tables on air and reports shots" do
    get "/api/internal/tracker/watch", headers: tracker
    assert_equal [], json, "no table is calibrated"

    @t2.update!(calibration: { corners: CORNERS })
    get "/api/internal/tracker/watch", headers: tracker
    assert_equal [ { "live_stream_id" => @live.id, "youtube_video_id" => "QWKH9s4dIPo",
                     "tables" => [ { "pool_table_id" => @t2.id, "calibration" => { "corners" => CORNERS } } ] } ], json

    seen = @live.started_at + 600
    post "/api/internal/tracker/shots", headers: tracker, as: :json, params: {
      source: "live", pool_table_id: @t2.id, live_stream_id: @live.id, moving_balls: 2,
      seen_from: seen.iso8601(3), seen_to: (seen + 4).iso8601(3)
    }
    assert_response :created
    shot = MatchShot.find(json["id"])
    assert_equal [ 600.0, 604.0, "live" ], [ shot.start_seconds, shot.end_seconds, shot.source ]

    get "/api/match_shots", params: { pool_table_id: @t2.id }, headers: @auth
    assert_equal [ shot.id ], json.map { _1["id"] }
    assert_nil json.first["trajectory"]
  end

  test "the tracker page says it is watching a live's shots" do
    cache, Rails.cache = Rails.cache, ActiveSupport::Cache::MemoryStore.new
    post "/api/tracker/watching", params: { youtube_video_id: "https://youtu.be/QWKH9s4dIPo" }, headers: @auth, as: :json
    assert_equal({ "lives" => 1, "every" => 30 }, json)
    assert @live.shots_watched?

    post "/api/tracker/watching", params: { youtube_video_id: "dQw4w9WgXcQ" }, headers: @auth, as: :json
    assert_equal 0, json["lives"], "a recorded video: nothing to analyse as it comes"

    post "/api/tracker/watching", params: { youtube_video_id: "QWKH9s4dIPo" }, headers: login("mesa@example.com"), as: :json
    assert_response :forbidden
  ensure
    Rails.cache = cache
  end

  test "the shot finder of the test page" do
    post "/api/tracker/scan", params: { youtube_video_id: "QWKH9s4dIPo", from: 750, to: 1050, pool_table_ids: [ @t1.id ] }, headers: @auth, as: :json
    assert_response :unprocessable_content, "Mesa 1 is not calibrated"

    @t1.update!(calibration: { corners: CORNERS })
    old = @t1.match_shots.create!(account: @club, source: "lab", youtube_video_id: "QWKH9s4dIPo", start_seconds: 800, end_seconds: 803)
    post "/api/tracker/scan", params: { youtube_video_id: "https://youtu.be/QWKH9s4dIPo", from: 750, to: 1050, pool_table_ids: [ @t1.id ] }, headers: @auth, as: :json
    assert_response :accepted
    scan_id = json["scan_id"]
    assert_not MatchShot.exists?(old.id), "a new scan replaces the last one's shots"
    assert_equal [ [ scan_id, "QWKH9s4dIPo", 750.0, 1050.0, [ @t1.id ] ] ],
                 @fake.scans.map { [ _1[:scan_id], _1[:video_id], _1[:from], _1[:to], _1[:tables].map { |t| t[:pool_table_id] } ] }

    post "/api/internal/tracker/shots", headers: tracker, as: :json, params: {
      source: "lab", scan_id:, pool_table_id: @t1.id, youtube_video_id: "QWKH9s4dIPo", start_seconds: 785.6, end_seconds: 790.13, moving_balls: 3
    }
    assert_response :created
    post "/api/internal/tracker/scan_progress", headers: tracker, as: :json,
                                                params: { scan_id:, pool_table_ids: [ @t1.id ], status: "done", done: 5, total: 5, shots: 1 }
    assert_response :no_content

    get "/api/match_shots", params: { youtube_video_id: "QWKH9s4dIPo" }, headers: @auth
    assert_equal [ [ 785.6, 790.13, "lab", "detected" ] ], json.map { _1.values_at("start_seconds", "end_seconds", "source", "status") }
  end
end
