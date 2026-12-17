require "test_helper"

# The public referee page of a table (QR code): scores that table's games with no sign-in
class RefereeTest < ActionDispatch::IntegrationTest
  def json = JSON.parse(response.body)

  setup do
    GameType.seed_built_in!
    @club = Account.create!(name: "Clube")
    @club.users.create!(name: "Mesa", email: "mesa@example.com", password: "secret123", role: "scorer")
    @table = @club.pool_tables.create!(name: "Mesa 1")
    @other = @club.pool_tables.create!(name: "Mesa 2")
    @nine = GameType.find_by!(key: "9_ball")
  end

  def queue_match(table)
    home, away = %w[Ana Rui].map { |n| @club.players.create!(name: "#{n} #{SecureRandom.hex(3)}") }
    m = @club.matches.create!(game_type: @nine, target: 2, kind: "singles")
    m.set_lineup!(home: [ home.id ], away: [ away.id ])
    m.assign_to!(table)
    m
  end

  def path(rest = "") = "/api/referee/#{@table.referee_token}#{rest}"

  test "plays a game of the table from start to end" do
    match = queue_match(@table)

    get path
    assert_response :success
    assert_equal @table.id, json["id"]
    assert_equal [ match.id ], json["queue"].map { _1["id"] }
    assert_nil json["referee_token"], "the page does not hand its key around"
    assert_nil json["overlay_token"]

    post path("/matches/#{match.id}/start"), params: { breaking_side: "away" }
    assert_response :success
    assert_equal "live", json["status"]
    assert_equal match.id, @table.reload.current_match_id

    post path("/matches/#{match.id}/score"), params: { side: "home" }
    post path("/matches/#{match.id}/score"), params: { side: "away" }
    post path("/matches/#{match.id}/undo")
    assert_equal [ 1, 0 ], [ json["home"]["score"], json["away"]["score"] ]

    post path("/shot_clock"), params: { op: "on" }
    assert_response :success
    assert json["on"]

    post path("/matches/#{match.id}/finish"), params: { winner_side: "home" }
    assert_response :success
    assert_equal "finished", match.reload.status
    assert_nil match.match_events.first.user_id
  end

  test "only the games of its own table" do
    elsewhere = queue_match(@other)
    post path("/matches/#{elsewhere.id}/start")
    assert_response :not_found
    post path("/matches/#{elsewhere.id}/score"), params: { side: "home" }
    assert_response :not_found
    assert_equal "scheduled", elsewhere.reload.status
  end

  test "starts a game of a tournament that chose its table, not of others" do
    mine, theirs = [ @table, @other ].map do |t|
      tour = @club.tournaments.create!(name: "Open", game_type: @nine, format: "round_robin", pool_table_ids: [ t.id ])
      2.times { |i| tour.entries.create!(player: @club.players.create!(name: "P#{t.id}-#{i}"), seed: i + 1) }
      tour.start!
      tour.fixtures.first.matches.first
    end
    get path
    assert_equal [ mine.id ], json["queue"].map { _1["id"] }
    post path("/matches/#{theirs.id}/start")
    assert_response :not_found
    post path("/matches/#{mine.id}/start")
    assert_response :success
    assert_equal @table.id, mine.reload.pool_table_id
  end

  test "unknown or old tokens are refused" do
    get "/api/referee/nope"
    assert_response :not_found
    get "/api/referee/#{@table.overlay_token}"
    assert_response :not_found

    old = @table.referee_token
    @table.regenerate_referee_token
    get "/api/referee/#{old}"
    assert_response :not_found
  end

  test "the scoring screen gets the token; owners make a new one" do
    @club.users.create!(name: "Dono", email: "dono@example.com", password: "secret123", role: "owner")
    post "/api/login", params: { email: "mesa@example.com", password: "secret123" }
    scorer = { "Authorization" => "Bearer #{json["token"]}" }
    get "/api/pool_tables/#{@table.id}", headers: scorer
    assert_equal @table.referee_token, json["referee_token"]
    post "/api/pool_tables/#{@table.id}/regenerate_referee_token", headers: scorer
    assert_response :forbidden

    post "/api/login", params: { email: "dono@example.com", password: "secret123" }
    post "/api/pool_tables/#{@table.id}/regenerate_referee_token", headers: { "Authorization" => "Bearer #{json["token"]}" }
    assert_response :success
    assert_not_equal @table.referee_token, json["referee_token"]
    assert_equal @table.reload.referee_token, json["referee_token"]
  end
end
