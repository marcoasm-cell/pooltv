# What the tracker service (tracker/ in the repo) asks PoolTV and tells it. Only the
# tracker calls these: the key is TRACKER_TOKEN, shared by both in the environment.
class Api::Internal::TrackerController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  before_action :authenticate_tracker!

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: "not found" }, status: :not_found
  end
  rescue_from ActiveRecord::RecordInvalid, Errors::InvalidState, ArgumentError do |e|
    render json: { error: e.message }, status: :unprocessable_content
  end
  rescue_from ActionController::ParameterMissing do |e|
    render json: { error: e.message }, status: :bad_request
  end

  # Lives on air whose tables are calibrated, for the tracker to watch
  def watch
    lives = LiveStream.where.not(started_at: nil).where(ended_at: nil).where.not(youtube_video_id: [ nil, "" ])
                      .includes(:pool_tables).filter_map do |live|
      tables = live.pool_tables.select { |t| t.active && t.calibrated? }
      next if tables.empty?

      { live_stream_id: live.id, youtube_video_id: live.youtube_video_id,
        tables: tables.map { |t| { pool_table_id: t.id, calibration: t.calibration } } }
    end
    render json: lives
  end

  # A shot the tracker saw: live (wall-clock times) or lab (seconds of a recorded video)
  def shots
    table = PoolTable.find(params.require(:pool_table_id))
    shot =
      if params[:source].to_s == "lab"
        table.match_shots.create!(account: table.account, source: "lab", scan_id: params[:scan_id],
                                  youtube_video_id: params.require(:youtube_video_id),
                                  start_seconds: params.require(:start_seconds).to_f, end_seconds: params.require(:end_seconds).to_f,
                                  moving_balls: params[:moving_balls].to_i)
      else
        live = table.account.live_streams.find(params.require(:live_stream_id))
        MatchShot.from_live!(table:, live:, moving_balls: params[:moving_balls],
                             seen_from: Time.iso8601(params.require(:seen_from)), seen_to: Time.iso8601(params.require(:seen_to)))
      end
    shot.broadcast
    render json: { id: shot.id }, status: :created
  end

  # How far a scan of the test page has got: passed on to the club's screens
  def scan_progress
    accounts = PoolTable.where(id: Array(params[:pool_table_ids])).includes(:account).map(&:account).uniq
    payload = { type: "tracker_scan", scan: params.permit(:scan_id, :status, :done, :total, :shots, :error).to_h }
    accounts.each { |a| ActionCable.server.broadcast(a.broadcast_stream, payload) }
    head :no_content
  end

  private

  def authenticate_tracker!
    expected = Tracker::Client.token
    ok = expected && authenticate_with_http_token { |token, _| ActiveSupport::SecurityUtils.secure_compare(token, expected) }
    render json: { error: "unauthorized" }, status: :unauthorized unless ok
  end
end
