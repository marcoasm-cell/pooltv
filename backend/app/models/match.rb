# One game played on one table. Either a tournament match (fixture with one
# match), a rubber of a team match (fixture with several matches) or a
# match outside any tournament.
class Match < ApplicationRecord
  SIDES = %w[home away].freeze
  KINDS = %w[singles doubles].freeze
  STATUSES = %w[scheduled live finished].freeze
  # Snooker: reds racked per frame (full table, and the shorter variants)
  SNOOKER_REDS = [ 15, 10, 6 ].freeze
  # Snooker: yellow, green, brown, blue, pink, black
  SNOOKER_COLOURS = (2..7).to_a.freeze
  # Snooker: what a foul gives the opponent (4 at least, or the ball's value)
  SNOOKER_FOULS = (4..7).to_a.freeze

  belongs_to :account
  belongs_to :fixture, optional: true
  belongs_to :game_type
  belongs_to :pool_table, optional: true
  has_many :match_players, -> { order(:position, :id) }, dependent: :destroy
  has_many :players, through: :match_players
  has_many :match_events, -> { order(:id) }, dependent: :destroy
  # Plays cut from the live of its table (see MatchClip)
  has_many :match_clips, -> { order(:start_seconds) }, dependent: :destroy
  # Shots the tracker saw while the match was played (see MatchShot)
  has_many :match_shots, -> { order(:start_seconds) }, dependent: :nullify

  # Key of the public page where anyone follows the match (/m/<token>)
  has_secure_token :public_token

  # Everything MatchSerializer reads, so serializing many matches costs a
  # handful of queries instead of a few per match
  # (SIDES_PRELOAD is enough with fixture: false)
  SIDES_PRELOAD = [ :game_type, { match_players: { player: { photo_attachment: :blob } } } ].freeze
  SERIALIZER_PRELOAD = [
    *SIDES_PRELOAD,
    # Only what the serializer always reads: this also runs on the caller's
    # objects (from after_commit), and an association loaded here that the
    # caller reads later would be stale (e.g. fixture.matches, which the
    # serializer only counts, or tournament.fixtures, read for some brackets)
    { fixture: [ :tournament, { home_entry: %i[team player] }, { away_entry: %i[team player] } ] },
    :match_clips
  ].freeze

  def self.preload_for_serializer(matches, associations = SERIALIZER_PRELOAD)
    ActiveRecord::Associations::Preloader.new(records: matches.compact, associations:).call
    matches
  end

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :target, numericality: { greater_than: 0 }
  validates :reds, inclusion: { in: SNOOKER_REDS }
  validates :breaking_side, :winner_side, inclusion: { in: SIDES }, allow_nil: true
  validate :pool_table_same_account

  # Whether the suggestions of its tournament's tables may change with it (a
  # transaction may save it several times, so not just the last save)
  after_save { @suggestions_changed ||= previously_new_record? || saved_change_to_status? || saved_change_to_pool_table_id? }
  after_destroy { @suggestions_changed = true }
  after_commit :broadcast

  def self.other_side(side)
    side == "home" ? "away" : "home"
  end

  def tournament
    fixture&.tournament
  end

  def public_stream
    "public:match:#{id}"
  end

  def scheduled? = status == "scheduled"
  def live? = status == "live"
  def finished? = status == "finished"

  def points_mode?
    game_type.points?
  end

  def frames_mode?
    game_type.frames?
  end

  def frame_points(side)
    side == "home" ? home_frame_points : away_frame_points
  end

  # Snooker: points still on the table in the frame in play (nil in other
  # games). Worked out from the frame's taps: a +1 is a red; once the reds
  # are gone the next tap is the colour after the last red, then each tap
  # of the lowest colour left takes it off. Fouls take nothing off.
  def points_remaining
    return nil unless frames_mode?

    reds_left = reds
    colour_after_red = false
    colours = SNOOKER_COLOURS.dup
    current_frame_events.each do |e|
      next if e.foul

      if reds_left.positive?
        next unless e.points == 1

        reds_left -= 1
        colour_after_red = reds_left.zero?
      elsif colour_after_red
        colour_after_red = false
      elsif e.points == colours.first
        colours.shift
      end
    end
    return reds_left * 8 + colours.sum if reds_left.positive?

    (colour_after_red ? colours.last.to_i : 0) + colours.sum
  end

  def side_players(side)
    match_players.select { |mp| mp.side == side }.map(&:player)
  end

  def lineup_complete?
    SIDES.all? { |side| match_players.count { |mp| mp.side == side } == players_per_side }
  end

  def players_per_side
    kind == "doubles" ? 2 : 1
  end

  # Name shown for a side: the players, or the fixture entry while the lineup
  # of a team rubber is still unknown.
  def side_name(side)
    names = side_players(side).map(&:display_name)
    return names.join(" / ") if names.any?

    entry = fixture&.public_send("#{side}_entry")
    # Broadcast to every viewer, so in the default language
    tbd = I18n.t("match.tbd", locale: I18n.default_locale)
    tournament&.team? ? tbd : (entry&.display_name || tbd)
  end

  def score(side)
    side == "home" ? home_score : away_score
  end

  # Replaces the players of both sides: { home: [ids], away: [ids] }
  def set_lineup!(home:, away:)
    raise Errors::InvalidState, I18n.t("app_errors.lineup_before_start") unless scheduled?

    transaction { replace_players!(home:, away:) }
    self
  end

  # A substitution in the game in play (forgotten before it started): other
  # players, same score
  def substitute_players!(home:, away:)
    raise Errors::InvalidState, I18n.t("app_errors.lineup_before_start") unless scheduled? || live?

    transaction { replace_players!(home:, away:) }
    touch # broadcast the new players to the scoreboard and the TV
    self
  end

  # Sets the result by hand: a game played away from the scoreboard, or a
  # result corrected afterwards. home/away (player ids) also change who
  # played it, e.g. a substitution nobody recorded at the table. The game
  # ends finished; a fixture it had decided is reopened first, which fails
  # once what it fed has started.
  def set_result!(home_score:, away_score:, home: nil, away: nil)
    raise Errors::InvalidState, I18n.t("app_errors.tournament_ended") if tournament&.ended_early

    scores = [ home_score, away_score ].map { |s| Integer(s.to_s, 10, exception: false) }
    raise ArgumentError, I18n.t("app_errors.invalid_result") if scores.any? { |s| s.nil? || s.negative? } || scores[0] == scores[1]
    if fixture && !finished? && !fixture.status.in?(%w[ready live])
      raise Errors::InvalidState, I18n.t("app_errors.fixture_not_ready")
    end

    transaction do
      lock!
      ended_at = finished_at
      if finished?
        update!(status: "live", winner_side: nil)
        fixture&.reopen_for!(self)
      end
      if home || away
        replace_players!(home: home || side_players("home").map(&:id), away: away || side_players("away").map(&:id))
      end
      raise Errors::InvalidState, I18n.t("app_errors.sides_need_players") unless lineup_complete?

      # The scoreboard history no longer adds up to this score: nothing to undo
      match_events.active.update_all(undone_at: Time.current)
      now = Time.current
      update!(home_score: scores[0], away_score: scores[1], home_frame_points: 0, away_frame_points: 0, status: "finished",
              winner_side: scores[0] > scores[1] ? "home" : "away",
              started_at: started_at || now, finished_at: ended_at || now, queue_position: nil)
      fixture&.match_started!
      fixture&.match_finished!
    end
    self
  end

  # Clears the result (admins) so the game can be played again: it goes back
  # to scheduled with no score. A fixture it had decided is reopened first,
  # which fails once what it fed has started. A game being played goes
  # back to waiting (see waiting_table); a finished one is left without a table.
  def clear_result!
    raise Errors::InvalidState, I18n.t("app_errors.no_result") unless live? || finished?
    raise Errors::InvalidState, I18n.t("app_errors.tournament_ended") if tournament&.ended_early

    transaction do
      lock!
      if finished?
        update!(status: "live", winner_side: nil, pool_table: nil)
        fixture&.reopen_for!(self)
      end
      match_events.active.update_all(undone_at: Time.current)
      table = waiting_table
      first = table && table.queue.where.not(id:).minimum(:queue_position)
      update!(status: "scheduled", pool_table: table, winner_side: nil, started_at: nil, finished_at: nil,
              home_score: 0, away_score: 0, home_frame_points: 0, away_frame_points: 0,
              queue_position: table && (first || 1) - 1)
      PoolTable.where(current_match_id: id).find_each { |t| t.update!(current_match: nil) }
      fixture&.match_unstarted!
    end
    self
  end

  # Puts the match in a table's queue (nil removes it from any table)
  def assign_to!(table)
    raise Errors::InvalidState, I18n.t("app_errors.match_finished") if finished?
    raise Errors::InvalidState, I18n.t("app_errors.live_match_table") if live? && table != pool_table

    previous = pool_table
    transaction do
      update!(pool_table: table, queue_position: table && (table.queue.maximum(:queue_position).to_i + 1))
      if previous && previous != table
        previous.update!(current_match: nil) if previous.current_match_id == id
      end
    end
  end

  # reds: snooker only, the reds racked in each frame
  def start!(table: pool_table, breaking_side: self.breaking_side, reds: self.reds)
    raise Errors::InvalidState, I18n.t("app_errors.match_status", status: I18n.t("match_statuses.#{status}")) unless scheduled?
    raise Errors::InvalidState, I18n.t("app_errors.match_needs_table") unless table
    raise Errors::InvalidState, I18n.t("app_errors.sides_need_players") unless lineup_complete?
    if fixture && fixture.status != "ready" && fixture.status != "live"
      raise Errors::InvalidState, I18n.t("app_errors.fixture_not_ready")
    end
    if table.current_match&.live? && table.current_match != self
      raise Errors::InvalidState, I18n.t("app_errors.table_already_playing", table: table.name)
    end
    if (busy = busy_player)
      raise Errors::InvalidState, I18n.t("app_errors.player_busy", player: busy.player.display_name, table: busy.match.pool_table&.name || I18n.t("app_errors.another_table"))
    end

    transaction do
      # Several tables may suggest the same game: only one of them starts it
      lock!
      raise Errors::InvalidState, I18n.t("app_errors.match_status", status: I18n.t("match_statuses.#{status}")) unless scheduled?

      update!(pool_table: table, status: "live", started_at: Time.current, queue_position: nil, breaking_side:, reds:)
      table.update!(current_match: self)
      fixture&.match_started!
    end
  end

  # Adds a rack (racks mode), a frame (frames mode) or points (points mode,
  # may be negative for fouls) to a side, finishing the match when the
  # target is reached. frame: true (frames mode) adds points to the frame in
  # play instead; winning a frame starts the next one from zero.
  # foul (snooker): side is who fouled; the points go to the opponent
  def score!(side, points: 1, user: nil, frame: false, foul: false)
    raise Errors::InvalidState, I18n.t("app_errors.match_not_live") unless live?
    raise ArgumentError, I18n.t("app_errors.unknown_side", side:) unless side.in?(SIDES)
    return add_foul!(side, points:, user:) if foul
    return add_frame_points!(side, points:, user:) if frame

    points = points.to_i
    points = 1 unless points_mode?
    raise ArgumentError, I18n.t("app_errors.zero_points") if points.zero?

    transaction do
      lock!
      event = match_events.create!(side:, points:, user:, breaking_side_before: breaking_side,
                                   home_frame_points_before: home_frame_points, away_frame_points_before: away_frame_points)
      self["#{side}_score"] += points
      self.breaking_side = next_breaker(side) unless points_mode?
      self.home_frame_points = self.away_frame_points = 0
      save!
      MatchClip.auto_for(self, event)
      finish!(side) if score(side) >= target
    end
    self
  end

  # Reverts the last score change, reopening the match if it had ended
  def undo!
    raise Errors::InvalidState, I18n.t("app_errors.nothing_to_undo") unless live? || finished?
    raise Errors::InvalidState, I18n.t("app_errors.tournament_ended") if tournament&.ended_early

    transaction do
      lock!
      event = match_events.active.last
      raise Errors::InvalidState, I18n.t("app_errors.nothing_to_undo") unless event

      reopen! if finished?
      if event.frame
        self["#{event.side}_frame_points"] -= event.points
      else
        self["#{event.side}_score"] -= event.points
        self.breaking_side = event.breaking_side_before
        self.home_frame_points = event.home_frame_points_before || 0
        self.away_frame_points = event.away_frame_points_before || 0
      end
      event.update!(undone_at: Time.current)
      # The rack it was cut for is gone
      clips = match_clips.where(match_event: event, source: "auto").to_a
      match_clips.destroy(*clips) if clips.any?
      save!
    end
    self
  end

  # Takes back a start made by mistake: the match goes back to scheduled
  # (see waiting_table). Only before anything was scored.
  def unstart!
    raise Errors::InvalidState, I18n.t("app_errors.match_not_live") unless live?
    raise Errors::InvalidState, I18n.t("app_errors.tournament_ended") if tournament&.ended_early

    transaction do
      lock!
      raise Errors::InvalidState, I18n.t("app_errors.unstart_after_score") if match_events.active.exists?

      table = pool_table
      waiting = waiting_table
      first = waiting && waiting.queue.where.not(id:).minimum(:queue_position)
      update!(status: "scheduled", pool_table: waiting, started_at: nil, home_score: 0, away_score: 0,
              home_frame_points: 0, away_frame_points: 0, queue_position: waiting && (first || 1) - 1)
      table.update!(current_match: nil) if table && table.current_match_id == id
      fixture&.match_unstarted!
    end
    self
  end

  # Ends the match. Also used for concessions and referee decisions.
  def finish!(winner_side)
    raise Errors::InvalidState, I18n.t("app_errors.match_not_live") unless live?
    raise ArgumentError, I18n.t("app_errors.unknown_side", side: winner_side) unless winner_side.in?(SIDES)

    transaction do
      update!(status: "finished", winner_side:, finished_at: Time.current)
      fixture&.match_finished!
    end
  end

  private

  # Where a game taken back from play waits: on no table when its tournament's
  # tables suggest it anyway, else first in the queue of the table it was on
  def waiting_table
    pool_table unless pool_table_id && tournament&.pool_table_ids&.include?(pool_table_id)
  end

  # Snooker: points (pots, or fouls given to the opponent) of the frame in
  # play. They never end the frame: the scorer taps the side that won it.
  def add_frame_points!(side, points:, user:, foul: false)
    raise ArgumentError, I18n.t("app_errors.no_frame_points") unless frames_mode?

    points = points.to_i
    raise ArgumentError, I18n.t("app_errors.zero_points") if points.zero?

    transaction do
      lock!
      match_events.create!(side:, points:, user:, frame: true, foul:, breaking_side_before: breaking_side)
      self["#{side}_frame_points"] += points
      save!
    end
    self
  end

  # Snooker: a foul by fouler_side, worth 4 to 7 points to the opponent
  def add_foul!(fouler_side, points:, user:)
    points = points.to_i
    raise ArgumentError, I18n.t("app_errors.invalid_foul") unless points.in?(SNOOKER_FOULS)

    add_frame_points!(fouler_side == "home" ? "away" : "home", points:, user:, foul: true)
  end

  # Snooker: the taps of the frame in play (those after the last frame won)
  def current_frame_events
    events = match_events.active
    last_frame_won = events.where(frame: false).maximum(:id)
    events = events.where(frame: true)
    events = events.where("match_events.id > ?", last_frame_won) if last_frame_won
    events.reorder(:id).to_a
  end

  def replace_players!(home:, away:)
    ids = Array(home).map(&:to_i) + Array(away).map(&:to_i)
    raise Errors::InvalidState, I18n.t("app_errors.player_twice") if ids.uniq.size != ids.size

    match_players.destroy_all
    { "home" => home, "away" => away }.each do |side, ids|
      ids = Array(ids).map(&:to_i)
      raise Errors::InvalidState, I18n.t("app_errors.players_per_side", kind: I18n.t("kinds.#{kind}"), count: players_per_side) if ids.size > players_per_side

      allowed = lineup_pool(side)
      ids.each_with_index do |pid, i|
        player = allowed.find { |p| p.id == pid }
        raise Errors::InvalidState, I18n.t("app_errors.player_cannot_play", player: pid, side: I18n.t("sides.#{side}")) unless player

        match_players.create!(player:, side:, position: i)
      end
    end
    match_players.reset
  end

  def reopen!
    update!(status: "live", winner_side: nil, finished_at: nil)
    fixture&.reopen_for!(self)
    pool_table&.update!(current_match: self) if pool_table && pool_table.current_match_id != id && !pool_table.current_match&.live?
  end

  def next_breaker(rack_winner)
    case game_type.break_rule
    when "winner" then rack_winner
    when "loser" then Match.other_side(rack_winner)
    else breaking_side && Match.other_side(breaking_side)
    end
  end

  # A player of this match who is in another live match right now
  def busy_player
    MatchPlayer.joins(:match)
               .where(matches: { status: "live", account_id: })
               .where.not(match_id: id)
               .where(player_id: match_players.map(&:player_id))
               .includes(:player, match: :pool_table)
               .first
  end

  # Players allowed on a side: the team roster in team tournaments, the entry
  # player in individual tournaments, any account player in standalone matches.
  def lineup_pool(side)
    entry = fixture&.public_send("#{side}_entry")
    if entry&.team then entry.team.players.to_a
    elsif entry&.player then [ entry.player ]
    else account.players.to_a
    end
  end

  def pool_table_same_account
    errors.add(:pool_table, :other_account) if pool_table && pool_table.account_id != account_id
  end

  def broadcast
    suggestions, @suggestions_changed = @suggestions_changed, false
    Broadcaster.match(self, suggestions:)
  end
end
