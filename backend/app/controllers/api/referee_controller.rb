# Public referee page of one table, reached by the QR code of the scoring
# screen: anyone with the table's referee token may start, score and finish
# the games of that table (and run its shot clock), and nothing else. No
# sign-in; live changes then arrive on RefereeChannel.
class Api::RefereeController < ApplicationController
  skip_before_action :authenticate!
  before_action :set_table
  before_action :set_match, except: %i[show shot_clock]

  # The table as the scoring screen loads it, with its queue
  def show
    queue = @table.upcoming
    render json: TableSerializer.call(@table, queue:)
              .merge(queue: queue.map { |m| MatchSerializer.call(m) }, branding: BrandingSerializer.call(@table.account))
  end

  # { breaking_side, reds }: a game waiting for this table
  def start
    @match.start!(table: @table, breaking_side: params[:breaking_side].presence || @match.breaking_side,
                  reds: params[:reds].presence&.to_i || @match.reds)
    @table.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  # Same as MatchesController#score
  def score
    bool = ActiveModel::Type::Boolean.new
    @match.score!(params.require(:side), points: params[:points] || 1,
                  frame: bool.cast(params[:frame]) || false, foul: bool.cast(params[:foul]) || false)
    @table.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  def undo
    @match.undo!
    @table.shot_clock_scored!(@match)
    render json: MatchSerializer.call(@match)
  end

  def unstart
    @match.unstart!
    render json: MatchSerializer.call(@match)
  end

  def finish
    @match.finish!(params.require(:winner_side))
    render json: MatchSerializer.call(@match)
  end

  # Same as PoolTablesController#shot_clock
  def shot_clock
    op = params.require(:op).to_s
    return render json: { error: "unknown op" }, status: :unprocessable_entity unless op.in?(PoolTable::SHOT_CLOCK_OPS)

    @table.shot_clock_op!(op, seconds: params[:seconds], side: params[:side].to_s)
    render json: @table.shot_clock_state
  end

  private

  def set_table
    @table = PoolTable.find_by!(referee_token: params[:token].to_s)
  end

  # Only the games of this table: the one on it (live, or
  # just finished), its queue and the tournament games it may play
  def set_match
    id = params[:id].to_i
    @match = if @table.current_match_id == id
      @table.current_match
    else
      @table.matches.find_by(id:) || @table.open_matches.find(id)
    end
  end
end
