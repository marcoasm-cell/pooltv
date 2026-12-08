# Live streams on air on the club's YouTube channel (see Youtube::LiveChecker),
# with the table each one shows. The club's owners can move a stream to
# another table when the title does not say which.
class Api::LiveStreamsController < ApplicationController
  before_action :require_manager!

  def index
    render json: streams_json
  end

  # { pool_table_id }: the table it shows; null goes back to the title
  def update
    stream = current_account.live_streams.find(params[:id])
    table_id = params[:pool_table_id].presence
    table = table_id && current_account.pool_tables.find_by(id: table_id)
    raise Errors::InvalidState, I18n.t("app_errors.unknown_table") if table_id && !table

    stream.update!(pool_table: table)
    current_account.pool_tables.each(&:broadcast)
    render json: streams_json
  end

  # Looks now, instead of waiting for the job
  def check
    raise Errors::InvalidState, I18n.t("app_errors.youtube_no_channel") unless current_account.youtube_channel_id

    Youtube::LiveChecker.new(current_account).check!
    render json: streams_json
  end

  private

  # Each stream with the tables it ends up on (by hand, by title, or the room's camera)
  def streams_json
    tables = current_account.pool_tables.to_a
    shown = tables.to_h { |t| [ t.id, LiveStream.for_table(t)&.id ] }
    {
      checked_at: current_account.reload.youtube_checked_at,
      streams: current_account.live_streams.order(:started_at, :id).map do |s|
        {
          id: s.id, video_id: s.video_id, title: s.title, started_at: s.started_at,
          pool_table_id: s.pool_table_id,
          table_ids: tables.select { shown[_1.id] == s.id }.map(&:id)
        }
      end
    }
  end
end
