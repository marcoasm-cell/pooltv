require "test_helper"

class RefereeChannelTest < ActionCable::Channel::TestCase
  test "streams the table of a referee token" do
    table = account.pool_tables.create!(name: "Mesa 1")
    subscribe token: table.referee_token
    assert subscription.confirmed?
    assert_has_stream table.broadcast_stream
  end

  test "rejects unknown tokens and the overlay tokens" do
    table = account.pool_tables.create!(name: "Mesa 1")
    subscribe token: "nope"
    assert subscription.rejected?
    subscribe token: table.overlay_token
    assert subscription.rejected?
  end
end
