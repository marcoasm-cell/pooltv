require "test_helper"

class LiveStreamsTest < ActionDispatch::IntegrationTest
  ID = "dQw4w9WgXcQ".freeze

  def json = JSON.parse(response.body)

  setup do
    @club = Account.create!(name: "Clube")
    @club.users.create!(name: "Dono", email: "dono@example.com", password: "secret123", role: "owner")
    @club.users.create!(name: "Mesa", email: "mesa@example.com", password: "secret123", role: "scorer")
    @auth = login("dono@example.com")
    @t1 = @club.pool_tables.create!(name: "Mesa 1")
    @t2 = @club.pool_tables.create!(name: "Mesa 2")
    @t3 = @club.pool_tables.create!(name: "Mesa 3")
    @original_key = ENV.delete("YOUTUBE_API_KEY")
  end

  teardown { ENV["YOUTUBE_API_KEY"] = @original_key }

  def login(email)
    post "/api/login", params: { email:, password: "secret123" }
    { "Authorization" => "Bearer #{json["token"]}" }
  end

  def create_live(**params)
    post "/api/live_streams", params: { url: "https://www.youtube.com/live/#{ID}", name: "Live", **params }, headers: @auth, as: :json
  end

  # A match being played on the table
  def start_match(table)
    GameType.seed_built_in!
    ids = %w[Ana Rui].map { |n| @club.players.create!(name: "#{n} #{table.id}").id }
    post "/api/matches", params: { game_type_id: GameType.find_by!(key: "9_ball").id, target: 3, home: [ ids[0] ], away: [ ids[1] ], pool_table_id: table.id }, headers: @auth
    id = json["id"]
    post "/api/matches/#{id}/start", params: { breaking_side: "home" }, headers: @auth
    assert_response :success
    @club.matches.find(id)
  end

  test "create, update and delete lives with their tables" do
    create_live(name: "Mesas 1 e 2", started_at: "2026-12-08T20:00:00Z", delay_seconds: 8, pool_table_ids: [ @t1.id, @t2.id ])
    assert_response :created
    room = json
    assert_equal ID, room["youtube_video_id"]
    assert_equal "https://www.youtube.com/watch?v=#{ID}", room["url"]
    assert_equal 8, room["delay_seconds"]
    assert room["ready"]
    assert_equal [ @t1.id, @t2.id ], room["pool_table_ids"]

    # Mesa 2 gets its own live: it moves, no error
    create_live(url: "https://youtu.be/bbbbbbbbbbb", name: "Mesa 2", pool_table_ids: [ @t2.id ])
    assert_response :created
    own = json
    assert_not own["ready"], "no start time: YouTube was not asked (no key) and none was typed"
    get "/api/live_streams", headers: @auth
    assert_equal({ room["id"] => [ @t1.id ], own["id"] => [ @t2.id ] }, json.to_h { [ _1["id"], _1["pool_table_ids"] ] })

    # The scoring screen knows the live of its table
    get "/api/pool_tables/#{@t1.id}", headers: login("mesa@example.com")
    assert_equal({ "id" => room["id"], "name" => "Mesas 1 e 2", "ready" => true, "youtube_video_id" => ID }, json["live_stream"])

    # Tables left out of the list are on no live any more
    patch "/api/live_streams/#{room["id"]}", params: { pool_table_ids: [ @t3.id ], ended_at: "2026-12-08T23:00:00Z" }, headers: @auth, as: :json
    assert_response :success
    assert_equal [ @t3.id ], json["pool_table_ids"]
    assert_not json["ready"]
    assert_nil @t1.reload.live_stream_id

    delete "/api/live_streams/#{own["id"]}", headers: @auth
    assert_response :no_content
    assert_nil @t2.reload.live_stream_id
  end

  test "a link that is not a YouTube video is refused" do
    create_live(url: "https://example.com/video")
    assert_response :unprocessable_content
    assert json["error"].present?
  end

  test "tables of another club are refused" do
    other = Account.create!(name: "Outro").pool_tables.create!(name: "X")
    create_live(pool_table_ids: [ other.id ])
    assert_response :not_found
    assert_nil other.reload.live_stream_id
  end

  test "scorers cannot manage lives" do
    get "/api/live_streams", headers: login("mesa@example.com")
    assert_response :forbidden
  end

  test "refresh without a key keeps the live as it was" do
    create_live
    post "/api/live_streams/#{json["id"]}/refresh", headers: @auth
    assert_response :success
    assert_not json["youtube_answered"]
    assert_nil json["started_at"]
  end

  test "save a play, see it on the public page and delete it" do
    @club.live_streams.create!(name: "Live", youtube_video_id: ID, started_at: 10.minutes.ago).pool_tables << @t1
    match = start_match(@t1)
    scorer = login("mesa@example.com")

    post "/api/matches/#{match.id}/clip", params: { title: "Tacada", before_seconds: 20, after_seconds: 3 }, headers: scorer
    assert_response :created
    clip = json
    assert_equal ID, clip["youtube_video_id"]
    assert_equal "Tacada", clip["title"]
    assert_in_delta 580, clip["start_seconds"], 2
    assert_equal 23, clip["end_seconds"] - clip["start_seconds"]

    get "/api/public/matches/#{match.public_token}"
    assert_equal [ clip["id"] ], json.dig("match", "clips").map { _1["id"] }
    assert_equal ID, json["tables"].find { _1["id"] == @t1.id }.dig("stream", "video_id")

    delete "/api/matches/#{match.id}/clips/#{clip["id"]}", headers: scorer
    assert_response :no_content
    get "/api/public/matches/#{match.public_token}"
    assert_empty json.dig("match", "clips")
  end

  test "the tournament page lists the plays of its games" do
    @club.live_streams.create!(name: "Live", youtube_video_id: ID, started_at: 10.minutes.ago).pool_tables << @t1
    GameType.seed_built_in!
    t = @club.tournaments.create!(name: "Open", game_type: GameType.find_by!(key: "9_ball"), format: "round_robin", target: 3)
    [ "Ana", "Rui" ].each_with_index { |n, i| t.entries.create!(player: @club.players.create!(name: n), seed: i + 1) }
    t.start!
    match = t.fixtures.first.matches.first
    match.start!(table: @t1, breaking_side: "home")
    MatchClip.cut!(match, title: "Boa")

    get "/api/public/tournaments/#{t.public_token}"
    assert_equal [ "Boa" ], json["clips"].map { _1["title"] }
    assert_equal({ "id" => match.id, "public_token" => match.public_token, "home" => "Ana", "away" => "Rui" }, json["clips"].first["match"])
  end

  test "no play without a live, or with the live ended" do
    match = start_match(@t1)
    post "/api/matches/#{match.id}/clip", headers: @auth
    assert_response :unprocessable_content
    assert_equal I18n.t("app_errors.clip_no_live", locale: :"pt-PT"), json["error"]

    @club.live_streams.create!(name: "Live", youtube_video_id: ID, started_at: 1.hour.ago, ended_at: 1.minute.ago).pool_tables << @t1
    post "/api/matches/#{match.id}/clip", headers: @auth.merge("Accept-Language" => "en")
    assert_response :unprocessable_content
    assert_equal I18n.t("app_errors.clip_live_not_ready", locale: :en), json["error"]
  end
end
