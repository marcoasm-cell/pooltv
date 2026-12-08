# Public pages where anyone follows a match or a tournament (the QR code on the
# overlays and the scoring screen). Read only; the token is the only key. Live
# changes then arrive on PublicChannel.
class Api::PublicController < ApplicationController
  skip_before_action :authenticate!

  # The tournament page lists this many of the latest plays
  TOURNAMENT_CLIPS = 50

  def match
    match = Match.find_by!(public_token: params[:token])
    Match.preload_for_serializer([ match ])
    render json: {
      branding: BrandingSerializer.call(match.account),
      tables: tables(match.account),
      match: MatchSerializer.call(match)
    }
  end

  def tournament
    tournament = Tournament.find_by!(public_token: params[:token])
    render json: {
      branding: BrandingSerializer.call(tournament.account),
      tables: tables(tournament.account),
      tournament: TournamentSerializer.call(tournament, details: true),
      clips: tournament_clips(tournament)
    }
  end

  private

  # Names of the tables, to say where a match is played, and the YouTube live
  # showing each one while it is on
  def tables(account)
    account.pool_tables.includes(:live_stream).map do |t|
      live = t.live_stream
      { id: t.id, name: t.name, stream: live&.ready? ? { video_id: live.youtube_video_id, title: live.name } : nil }
    end
  end

  # The latest plays of the tournament's games, each with who played it
  def tournament_clips(tournament)
    clips = MatchClip.where(match_id: Match.where(fixture_id: tournament.fixtures.select(:id)).select(:id))
                     .preload(match: [ { match_players: :player }, { fixture: [ :tournament, { home_entry: %i[team player] }, { away_entry: %i[team player] } ] } ])
                     .order(created_at: :desc, id: :desc).limit(TOURNAMENT_CLIPS)
    clips.map do |c|
      m = c.match
      ClipSerializer.call(c).merge(
        match: { id: m.id, public_token: m.public_token, home: m.side_name("home"), away: m.side_name("away") }
      )
    end
  end
end
