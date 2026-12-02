class Api::FixturesController < ApplicationController
  before_action :require_manager!, except: %i[show substitute]
  before_action :set_fixture

  def show
    render json: FixtureSerializer.call(@fixture)
  end

  def walkover
    @fixture.walkover!(params.require(:winner_side))
    render json: FixtureSerializer.call(@fixture.reload)
  end

  # Decider for a team match tied in an elimination round
  def add_rubber
    @fixture.add_rubber!(params[:kind].presence || "singles")
    render json: FixtureSerializer.call(@fixture.reload)
  end

  # Standalone team match: { side, slot (0-based position), player_id, live }.
  # live: the game in play in that position changes player too (a substitution
  # forgotten before it started)
  def substitute
    @fixture.substitute!(params.require(:side), params.require(:slot), params.require(:player_id),
                         include_live: ActiveModel::Type::Boolean.new.cast(params[:live]) || false)
    render json: FixtureSerializer.call(@fixture.reload)
  end

  # Fixes the first-round draw: { slot, other_fixture_id, other_slot }
  def swap
    other = Fixture.joins(:tournament).where(tournaments: { account_id: current_account.id }).find(params.require(:other_fixture_id))
    Fixture.swap!(@fixture, params.require(:slot), other, params.require(:other_slot))
    render json: FixtureSerializer.call(@fixture.reload)
  end

  private

  def set_fixture
    @fixture = Fixture.joins(:tournament).where(tournaments: { account_id: current_account.id }).find(params[:id])
  end
end
