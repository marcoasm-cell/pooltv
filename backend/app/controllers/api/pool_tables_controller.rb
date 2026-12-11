class Api::PoolTablesController < ApplicationController
  before_action :require_manager!, except: %i[index show shot_clock]
  before_action :set_table, except: %i[index create]

  def index
    render json: current_account.pool_tables.includes(:live_stream).map { |t| TableSerializer.call(t, admin: current_user.manager?, live: true) }
  end

  def show
    queue = @table.queue.to_a
    # The referee QR code of the scoring screen (any user who can score it)
    render json: TableSerializer.call(@table, admin: current_user.manager?, queue:, live: true)
              .merge(queue: queue.map { |m| MatchSerializer.call(m) }, referee_token: @table.referee_token)
  end

  def create
    position = current_account.pool_tables.maximum(:position).to_i + 1
    table = current_account.pool_tables.create!(table_params.with_defaults(position:))
    render json: TableSerializer.call(table, admin: true, live: true), status: :created
  end

  def update
    @table.update!(table_params)
    Tournament.fill_free_tables!(current_account) if @table.saved_change_to_active?
    render json: TableSerializer.call(@table, admin: true, live: true)
  end

  def destroy
    raise Errors::InvalidState, I18n.t("app_errors.table_busy", table: @table.name) if @table.current_match&.live?

    @table.update!(current_match: nil)
    @table.destroy!
    # Its unplayed tournament games go to the other free tables
    Tournament.fill_free_tables!(current_account)
    head :no_content
  end

  # New overlay link; the old one stops working
  def regenerate_token
    @table.regenerate_overlay_token
    render json: TableSerializer.call(@table, admin: true, live: true)
  end

  # New referee link (QR code); whoever had the old one can no longer score
  def regenerate_referee_token
    @table.regenerate_referee_token
    render json: TableSerializer.call(@table, admin: true, live: true).merge(referee_token: @table.referee_token)
  end

  # Takes the finished match off the table so the overlay goes idle
  def clear
    raise Errors::InvalidState, I18n.t("app_errors.table_busy", table: @table.name) if @table.current_match&.live?

    @table.update!(current_match: nil)
    render json: TableSerializer.call(@table, admin: true, live: true)
  end

  # A scorer's tap on the shot clock: { op, seconds (duration), side (extend) }
  def shot_clock
    op = params.require(:op).to_s
    return render json: { error: "unknown op" }, status: :unprocessable_entity unless op.in?(PoolTable::SHOT_CLOCK_OPS)

    @table.shot_clock_op!(op, seconds: params[:seconds], side: params[:side].to_s)
    render json: @table.shot_clock_state
  end

  private

  def set_table
    @table = current_account.pool_tables.find(params[:id])
  end

  def table_params
    permitted = params.permit(:name, :position, :active)
    if params[:overlay_settings].is_a?(ActionController::Parameters)
      permitted[:overlay_settings] = params[:overlay_settings].permit(:visible, *(Account::OVERLAY_DEFAULTS.keys - Account::ACCOUNT_ONLY_SETTINGS)).to_h
    end
    # The 4 corners of the cloth for the tracker; null clears them
    if params.key?(:calibration)
      permitted[:calibration] = params[:calibration].respond_to?(:to_unsafe_h) ? params[:calibration].to_unsafe_h : params[:calibration]
    end
    permitted
  end
end
