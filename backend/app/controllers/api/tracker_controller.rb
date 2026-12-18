# The club's side of the tracker (managers): frames of a video for marking a table's
# corners, the corners found by the tracker, and the shot finder of the test page
class Api::TrackerController < ApplicationController
  before_action :require_manager!

  rescue_from Errors::TrackerUnavailable do |e|
    render json: { error: e.message }, status: :bad_gateway
  end

  # GET ?video_id=&at= : a JPEG of second `at` of the video (of now, on a live)
  def snapshot
    jpeg = Tracker.client.snapshot(video_id, at: at)
    send_data jpeg, type: "image/jpeg", disposition: "inline"
  end

  # POST { video_id, at, roi: [x0, y0, x1, y1] } : the cloth's corners as fractions of the frame
  def corners
    roi = Array(params[:roi]).map(&:to_f).presence
    render json: { corners: Tracker.client.corners(video_id, at: at, roi:) }
  end

  # POST { youtube_video_id } : the tracker page has this video's shots open. If it is a
  # live on air, its shots are analysed as they come for the next LiveStream::WATCH_TTL
  def watching
    video = Youtube::Client.video_id_from(params.require(:youtube_video_id).to_s)
    lives = video ? current_account.live_streams.where(youtube_video_id: video, ended_at: nil).where.not(started_at: nil) : []
    lives.each(&:watch_shots!)
    render json: { lives: lives.size, every: LiveStream::WATCH_EVERY.to_i }
  end

  # POST { youtube_video_id, from, to, pool_table_ids } : looks for shots in a stretch
  # of a recorded video; they come in one by one (cable "shot", "tracker_scan")
  def scan
    from, to = params.require(:from).to_f, params.require(:to).to_f
    raise ArgumentError, "to <= from" unless to > from
    raise ArgumentError, "at most 30 minutes at a time" if to - from > 1800

    tables = current_account.pool_tables.where(id: Array(params.require(:pool_table_ids))).to_a
    raise ActiveRecord::RecordNotFound if tables.empty?

    uncalibrated = tables.reject(&:calibrated?)
    raise Errors::InvalidState, I18n.t("app_errors.table_not_calibrated", table: uncalibrated.map(&:name).join(", ")) if uncalibrated.any?

    video = Youtube::Client.video_id_from(params.require(:youtube_video_id)) || raise(ArgumentError, I18n.t("app_errors.youtube_invalid_url"))
    scan_id = SecureRandom.hex(8)
    # A new scan of the same stretch replaces the shots of the last one
    MatchShot.where(pool_table: tables, source: "lab", youtube_video_id: video, start_seconds: from..to).delete_all
    Tracker.client.scan(scan_id:, video_id: video, from:, to:,
                        tables: tables.map { |t| { pool_table_id: t.id, calibration: t.calibration } })
    render json: { scan_id:, youtube_video_id: video }, status: :accepted
  end

  private

  def video_id
    Youtube::Client.video_id_from(params.require(:video_id)) || raise(ArgumentError, I18n.t("app_errors.youtube_invalid_url"))
  end

  def at = params[:at].presence&.to_f
end
