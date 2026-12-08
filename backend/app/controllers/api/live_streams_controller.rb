# The club's YouTube lives and the tables each one shows (owners only).
# A table is on one live at most: putting it on a live takes it off any other.
class Api::LiveStreamsController < ApplicationController
  before_action :require_manager!
  before_action :set_live, except: %i[index create]

  def index
    lives = current_account.live_streams.includes(:pool_tables).order(:created_at, :id)
    render json: lives.map { |l| LiveStreamSerializer.call(l) }
  end

  # { name?, url, started_at?, delay_seconds?, pool_table_ids: [] }
  # With no start time (or name) they come from YouTube, when it answers.
  def create
    live = current_account.live_streams.new
    save_live!(live)
    render json: LiveStreamSerializer.call(live), status: :created
  end

  def update
    save_live!(@live)
    render json: LiveStreamSerializer.call(@live)
  end

  # The tables are left without a live; the clips stay
  def destroy
    tables = @live.pool_tables.to_a
    @live.destroy!
    tables.each { |t| t.reload.broadcast }
    head :no_content
  end

  # Asks YouTube again when the live started and ended: a live registered
  # before going on air gets its start time here
  def refresh
    details = Youtube::Client.new.live_details(@live.youtube_video_id)
    if details
      @live.started_at = details[:actual_start_time] if details[:actual_start_time]
      @live.ended_at = details[:actual_end_time] if details[:actual_end_time]
      @live.save!
      @live.pool_tables.each(&:broadcast)
    end
    render json: LiveStreamSerializer.call(@live).merge(youtube_answered: !details.nil?)
  end

  private

  def set_live
    @live = current_account.live_streams.find(params[:id])
  end

  def save_live!(live)
    if params.key?(:url) || live.new_record?
      video_id = Youtube::Client.video_id_from(params[:url])
      raise Errors::InvalidState, I18n.t("app_errors.youtube_invalid_url") unless video_id

      if video_id != live.youtube_video_id
        live.youtube_video_id = video_id
        # Another video: its own times
        live.started_at = live.ended_at = nil
      end
    end
    live.name = params[:name].to_s.strip if params.key?(:name)
    live.delay_seconds = params[:delay_seconds].presence || 0 if params.key?(:delay_seconds)
    live.started_at = params[:started_at].presence if params.key?(:started_at)
    live.ended_at = params[:ended_at].presence if params.key?(:ended_at)
    fill_from_youtube(live)
    live.name = "YouTube #{live.youtube_video_id}" if live.name.blank?

    before = live.persisted? ? live.pool_tables.to_a : []
    tables = params.key?(:pool_table_ids) ? table_list : nil
    LiveStream.transaction do
      live.save!
      if tables
        # Moved here from any other live; those left out are on no live
        (before - tables).each { |t| t.update!(live_stream: nil) }
        tables.each { |t| t.update!(live_stream: live) unless t.live_stream_id == live.id }
        live.pool_tables.reset
      end
    end
    # The scoring screens of the tables touched show the clip button or not
    (before | live.pool_tables.to_a).each(&:broadcast)
  end

  # What YouTube says, for what the club did not type
  def fill_from_youtube(live)
    return if live.started_at && live.name.present?

    details = Youtube::Client.new.live_details(live.youtube_video_id)
    return unless details

    live.started_at ||= details[:actual_start_time]
    live.ended_at ||= details[:actual_end_time]
    live.name = details[:title] if live.name.blank?
  end

  def table_list
    ids = Array(params[:pool_table_ids]).compact_blank.map(&:to_i).uniq
    tables = current_account.pool_tables.where(id: ids).to_a
    raise ActiveRecord::RecordNotFound, I18n.t("app_errors.unknown_table") if tables.size != ids.size

    tables
  end
end
