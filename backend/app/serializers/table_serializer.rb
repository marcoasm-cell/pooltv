module TableSerializer
  module_function

  # queue: the table's queue already loaded, to avoid querying it again (its
  # matches get preloaded here, together with the current match)
  # live: with the table's YouTube live (signed-in clients only, never the
  # public overlay endpoints)
  def call(table, admin: false, queue: nil, live: false)
    queue ||= table.queue.limit(1).to_a
    Match.preload_for_serializer([ table.current_match, *queue ])
    up_next = queue.first
    data = {
      id: table.id, name: table.name, position: table.position, active: table.active,
      overlay: table.overlay_config,
      shot_clock: table.shot_clock_state,
      current_match: table.current_match && MatchSerializer.call(table.current_match),
      next_match: up_next && MatchSerializer.call(up_next, fixture: false)
    }
    if up_next && players_hidden?(up_next)
      # The overlays announce the teams instead of the players
      f = up_next.fixture
      data[:next_match].merge!(players_hidden: true, team_names: { home: f.home_entry&.team&.name, away: f.away_entry&.team&.name })
    elsif up_next
      data[:next_match][:players_hidden] = false
    end
    if admin
      data[:overlay_token] = table.overlay_token
      data[:calibration] = table.calibration
    end
    data[:live_stream] = live_stream(table) if live
    data
  end

  # The live the table is on, and whether clips can be cut from it now
  def live_stream(table)
    live = table.live_stream
    live && { id: live.id, name: live.name, ready: live.ready?, youtube_video_id: live.youtube_video_id }
  end

  # A rubber of a team match set not to show who plays (see Tournament#show_player_names)
  def players_hidden?(match)
    t = match.fixture&.tournament
    !!t&.team? && !t.show_player_names
  end
end
