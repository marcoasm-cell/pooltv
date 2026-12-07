require "test_helper"

class UsersTest < ActionDispatch::IntegrationTest
  def json = JSON.parse(response.body)

  setup do
    club = Account.create!(name: "Bar do Zé")
    @owner = club.users.create!(name: "Zé", email: "ze@example.com", password: "secret123", role: "owner")
    @scorer = club.users.create!(name: "Mesa 1", email: "mesa1@example.com", password: "secret123", role: "scorer")
    post "/api/login", params: { email: "ze@example.com", password: "secret123" }
    @auth = { "Authorization" => "Bearer #{json["token"]}" }
  end

  test "an owner edits a user, keeping the password when left blank" do
    patch "/api/users/#{@scorer.id}", params: { name: "Mesa 2", email: "mesa2@example.com", password: "", role: "owner" }, headers: @auth
    assert_response :success
    assert_equal({ "name" => "Mesa 2", "email" => "mesa2@example.com", "role" => "owner" }, json.slice("name", "email", "role"))
    assert @scorer.reload.authenticate("secret123")

    patch "/api/users/#{@scorer.id}", params: { password: "newpass123" }, headers: @auth
    assert_response :success
    assert @scorer.reload.authenticate("newpass123")
  end

  test "an owner edits their own details but not their own role" do
    patch "/api/users/#{@owner.id}", params: { name: "José", role: "owner" }, headers: @auth
    assert_response :success
    assert_equal "José", @owner.reload.name

    patch "/api/users/#{@owner.id}", params: { role: "scorer" }, headers: @auth
    assert_response :unprocessable_content
    assert_equal "owner", @owner.reload.role
  end
end
