# Shots the tracker saw (see MatchShot)
class Api::MatchShotsController < ApplicationController
  before_action :require_manager!, only: :analyse

  rescue_from Errors::TrackerUnavailable do |e|
    render json: { error: e.message }, status: :bad_gateway
  end

  # ?pool_table_id= &youtube_video_id= &match_id= &hidden=1 (with the hidden ones too)
  def index
    shots = current_account.match_shots.chronological
    shots = shots.where(pool_table_id: params[:pool_table_id]) if params[:pool_table_id].present?
    shots = shots.where(youtube_video_id: params[:youtube_video_id]) if params[:youtube_video_id].present?
    shots = shots.where(match_id: params[:match_id]) if params[:match_id].present?
    shots = shots.visible unless params[:hidden].present?
    render json: shots.limit(1000).map { |s| ShotSerializer.call(s, trajectory: false) }
  end

  def show
    render json: ShotSerializer.call(current_account.match_shots.find(params[:id]))
  end

  # Works out the balls' paths (in the background: the shot comes back by cable)
  def analyse
    shot = current_account.match_shots.find(params[:id])
    shot.update!(status: "detected") if params[:again].present? && shot.status.in?(%w[ready failed empty])
    render json: ShotSerializer.call(shot.analyse!)
  end
end
