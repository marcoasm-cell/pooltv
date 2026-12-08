# Scorers may play matches (lineup, start, unstart, score, undo, finish); setting
# matches up is for admins.
class Api::MatchesController < ApplicationController
  before_action :require_manager!, only: %i[create update destroy assign result clear_result]
  before_action :set_match, except: %i[index create]

  def index
    matches = current_account.matches.includes(:game_type, :match_clips, match_players: :player, fixture: :tournament)
    matches = matches.where(status: params[:status].split(",")) if params[:status].present?
    matches = matches.where(pool_table_id: params[:pool_table_id]) if params.key?(:pool_table_id)
    # One tournament or several (tournament_id=1,2)
    matches = matches.where(fixture_id: Fixture.where(tournament_id: params[:tournament_id].to_s.split(",")).select(:id)) if params[:tournament_id].present?
    render json: matches.order(:queue_position, :id).limit(500).map { |m| MatchSerializer.call(m) }
  end

  def show
    render json: MatchSerializer.call(@match)
  end

  # Match outside any tournament.
  # Both take an optional name, shown on the overlay.
  #   Players: { game_type_id, target, kind, home: [ids], away: [ids], pool_table_id }
  #   Teams:   { game_type_id, race_to, kind: "team", home_team_id, away_team_id,
  #              home_order: [ids], away_order: [ids],
  #              home_reserves: [ids], away_reserves: [ids], pool_table_ids: [ids] }
  # A team match answers with the tournament that holds its rubbers.
  def create
    game_type = current_account.game_types.find(params.require(:game_type_id))
    return create_team_match(game_type) if params[:kind] == "team"

    match = Match.transaction do
      m = current_account.matches.create!(game_type:, target: params[:target].presence || game_type.default_target,
                                          kind: params[:kind].presence || "singles", name: params[:name].to_s.strip.presence)
      m.set_lineup!(home: params[:home], away: params[:away])
      m.assign_to!(current_account.pool_tables.find(params[:pool_table_id])) if params[:pool_table_id].present?
      m
    end
    render json: MatchSerializer.call(match), status: :created
  end

  def update
    raise Errors::InvalidState, I18n.t("app_errors.only_scheduled_change") unless @match.scheduled?

    @match.update!(params.permit(:target, :breaking_side, :queue_position, :reds))
    render json: MatchSerializer.call(@match)
  end

  def destroy
    raise Errors::InvalidState, I18n.t("app_errors.tournament_match_delete") if @match.fixture
    raise Errors::InvalidState, I18n.t("app_errors.live_match_delete") if @match.live?

    PoolTable.where(current_match_id: @match.id).update_all(current_match_id: nil)
    @match.destroy!
    Tournament.fill_free_tables!(current_account) if @match.pool_table_id
    head :no_content
  end

  def lineup
    if @match.fixture&.home_entry&.lineup.present?
      raise Errors::InvalidState, I18n.t("app_errors.lineup_by_substitution")
    end

    @match.set_lineup!(home: params[:home], away: params[:away])
    render json: MatchSerializer.call(@match)
  end

  def assign
    table = params[:pool_table_id].presence && current_account.pool_tables.find(params[:pool_table_id])
    @match.assign_to!(table)
    render json: MatchSerializer.call(@match)
  end

  def start
    table = params[:pool_table_id].present? ? current_account.pool_tables.find(params[:pool_table_id]) : @match.pool_table
    @match.start!(table:, breaking_side: params[:breaking_side].presence || @match.breaking_side,
                  reds: params[:reds].presence&.to_i || @match.reds)
    table.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  # { side: "home"|"away", points: n } (points only for points games)
  # Snooker: frame: true for frame points; foul: true with side the one who
  # fouled (the points go to the opponent)
  def score
    bool = ActiveModel::Type::Boolean.new
    @match.score!(params.require(:side), points: params[:points] || 1, user: current_user,
                  frame: bool.cast(params[:frame]) || false, foul: bool.cast(params[:foul]) || false)
    @match.pool_table&.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  def undo
    @match.undo!
    @match.pool_table&.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  # A start made by mistake: back to scheduled, before anything was scored
  def unstart
    @match.unstart!
    render json: MatchSerializer.call(@match)
  end

  # Concession or referee decision
  def finish
    @match.finish!(params.require(:winner_side))
    render json: MatchSerializer.call(@match)
  end

  # Saves what just happened on the table: { title?, before_seconds = 30, after_seconds = 5 }
  # A stretch of the table's YouTube live; 422 when the table is on no live,
  # or on one that has not started or has ended.
  def clip
    before = (params[:before_seconds].presence || MatchClip::BEFORE).to_i.clamp(0, 600)
    after = (params[:after_seconds].presence || MatchClip::AFTER).to_i.clamp(0, 600)
    clip = MatchClip.cut!(@match, before:, after:, user: current_user, title: params[:title].to_s.strip.presence)
    # The public page and the scoring screen get it with the match
    Broadcaster.match(@match)
    render json: ClipSerializer.call(clip), status: :created
  end

  def destroy_clip
    clip = @match.match_clips.find(params[:clip_id])
    @match.match_clips.destroy(clip)
    Broadcaster.match(@match)
    head :no_content
  end

  # Result set by hand (admins): { home_score, away_score, home: [ids], away: [ids] }
  # The player lists are optional and change who played the game.
  def result
    @match.set_result!(home_score: params.require(:home_score), away_score: params.require(:away_score),
                       home: params.key?(:home) ? Array(params[:home]) : nil,
                       away: params.key?(:away) ? Array(params[:away]) : nil)
    render json: MatchSerializer.call(@match)
  end

  # Result cleared (admins): the game goes back to scheduled, to be played again
  def clear_result
    @match.clear_result!
    render json: MatchSerializer.call(@match)
  end

  private

  def create_team_match(game_type)
    tournament = TeamMatchBuilder.new(
      current_account,
      game_type:,
      race_to: params.require(:race_to),
      home_team: current_account.teams.find(params.require(:home_team_id)),
      away_team: current_account.teams.find(params.require(:away_team_id)),
      home_order: params[:home_order], away_order: params[:away_order],
      home_reserves: params[:home_reserves], away_reserves: params[:away_reserves],
      pool_tables: team_match_tables, name: params[:name],
      show_player_names: ActiveModel::Type::Boolean.new.cast(params[:show_player_names]) || false
    ).build!
    render json: TournamentSerializer.call(tournament.reload, details: true), status: :created
  end

  # Tables in the order given; pool_table_id alone also works
  def team_match_tables
    ids = Array(params[:pool_table_ids].presence || params[:pool_table_id].presence).map(&:to_i)
    tables = current_account.pool_tables.where(id: ids).index_by(&:id)
    raise ActiveRecord::RecordNotFound, I18n.t("app_errors.unknown_table") if tables.size != ids.uniq.size

    ids.uniq.map { |id| tables[id] }
  end

  def set_match
    @match = current_account.matches.find(params[:id])
  end
end
