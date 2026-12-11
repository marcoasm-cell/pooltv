# Public stream of a table's referee page (QR code), keyed by its referee
# token: the table's snapshots and shot clock, the same as its overlay gets.
class RefereeChannel < ApplicationCable::Channel
  def subscribed
    token = params[:token].to_s
    table = PoolTable.find_by(referee_token: token) if token.present?
    return reject unless table

    stream_from table.broadcast_stream
  end
end
