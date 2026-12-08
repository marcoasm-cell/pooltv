require "test_helper"

class LiveStreamsTest < ActionDispatch::IntegrationTest
  def json = JSON.parse(response.body)

  setup do
    @club = Account.create!(name: "Clube", youtube_channel_id: "UC#{"x" * 22}", youtube_channel_name: "Clube TV")
    @club.users.create!(name: "Dono", email: "dono@example.com", password: "secret123", role: "owner")
    @club.users.create!(name: "Mesa", email: "mesa@example.com", password: "secret123", role: "scorer")
    @auth = login("dono@example.com")
    @t1 = @club.pool_tables.create!(name: "Mesa 1")
    @t2 = @club.pool_tables.create!(name: "Mesa 2")
    @stream = @club.live_streams.create!(video_id: "vid1", title: "Mesa 1 ao vivo", started_at: Time.current)
  end

  def login(email)
    post "/api/login", params: { email:, password: "secret123" }
    { "Authorization" => "Bearer #{json["token"]}" }
  end

  test "the scoring screen gets the table's stream" do
    get "/api/pool_tables/#{@t1.id}", headers: login("mesa@example.com")
    assert_equal({ "video_id" => "vid1", "title" => "Mesa 1 ao vivo" }, json["stream"])
    get "/api/pool_tables/#{@t2.id}", headers: @auth
    assert_nil json["stream"]
  end

  test "owners see the streams and move one to another table" do
    get "/api/live_streams", headers: @auth
    assert_equal [ @t1.id ], json["streams"].first["table_ids"]

    patch "/api/live_streams/#{@stream.id}", params: { pool_table_id: @t2.id }, headers: @auth
    assert_response :success
    assert_equal [ @t2.id ], json["streams"].first["table_ids"]

    patch "/api/live_streams/#{@stream.id}", params: { pool_table_id: "" }, headers: @auth
    assert_equal [ @t1.id ], json["streams"].first["table_ids"]

    other = Account.create!(name: "Outro").pool_tables.create!(name: "X")
    patch "/api/live_streams/#{@stream.id}", params: { pool_table_id: other.id }, headers: @auth
    assert_response :unprocessable_content
  end

  test "scorers cannot change streams" do
    get "/api/live_streams", headers: login("mesa@example.com")
    assert_response :forbidden
  end

  test "the public page knows each table's stream" do
    GameType.seed_built_in!
    players = %w[Ana Rui].map { |n| post("/api/players", params: { name: n }, headers: @auth) && json["id"] }
    post "/api/matches", params: { game_type_id: GameType.find_by!(key: "9_ball").id, target: 3, home: [ players[0] ], away: [ players[1] ], pool_table_id: @t1.id }, headers: @auth
    get "/api/public/matches/#{json["public_token"]}"
    assert_equal "vid1", json["tables"].find { _1["id"] == @t1.id }.dig("stream", "video_id")
  end

  test "removing the channel ends its streams" do
    get "/api/account", headers: @auth
    assert_equal "Clube TV", json.dig("youtube", "channel_name")

    patch "/api/account", params: { youtube_channel: "" }, headers: @auth
    assert_response :success
    assert_nil json.dig("youtube", "channel_id")
    assert_equal 0, @club.live_streams.count
  end
end
