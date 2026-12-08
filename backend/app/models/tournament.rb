class Tournament < ApplicationRecord
  KINDS = %w[individual team].freeze
  FORMATS = %w[single_elimination double_elimination round_robin friendly].freeze
  STATUSES = %w[draft running finished].freeze
  TEAM_WIN_CONDITIONS = %w[rubbers racks].freeze
  RUBBER_KINDS = %w[singles doubles].freeze

  belongs_to :account
  belongs_to :game_type
  has_many :entries, dependent: :destroy
  has_many :fixtures, -> { order(:bracket, :round, :position) }, dependent: :destroy

  # Key of the public page with the bracket or the standings (/t/<token>)
  has_secure_token :public_token

  before_validation :default_target
  # Start, reset, end: the public page loads the tournament again
  after_commit :broadcast_public, on: :update
  # The overlays of the tables playing it show or hide the player names
  after_commit :broadcast_tables, on: :update, if: :saved_change_to_show_player_names?
  # A draw only fits the format it was made for
  after_update :clear_draw!, if: :saved_change_to_format?

  validates :name, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :format, inclusion: { in: FORMATS }
  validates :status, inclusion: { in: STATUSES }
  validates :team_win_condition, inclusion: { in: TEAM_WIN_CONDITIONS }
  validates :target, numericality: { greater_than: 0 }
  validates :team_target, numericality: { greater_than: 0 }, allow_nil: true
  validate :game_type_available
  validate :team_match_format_valid, if: :team?
  validate :pool_tables_valid

  before_validation :normalize_pool_table_ids

  def team?
    kind == "team"
  end

  def draft?
    status == "draft"
  end

  def elimination?
    format.in?(%w[single_elimination double_elimination])
  end

  # Draws are only possible where nobody has to advance
  def draws_allowed?
    !elimination?
  end

  def start!
    raise Errors::InvalidState, I18n.t("app_errors.tournament_started") unless draft?
    raise Errors::InvalidState, I18n.t("app_errors.min_entries") if entries.count < 2
    raise Errors::InvalidState, I18n.t("app_errors.friendly_entries") if format == "friendly" && entries.count != 2

    transaction do
      BracketBuilder.new(self).build!
      update!(status: "running")
    end
  end

  # First-round draw of an elimination bracket, chosen before the start and
  # used by BracketBuilder when every entry has a position
  def drawn?
    elimination? && entries.any? && entries.all?(&:draw_position)
  end

  # Draws the first round now (top seeds apart, the rest at random) so it can
  # be looked at and changed before the start
  def draw!
    raise Errors::InvalidState, I18n.t("app_errors.draw_before_start") unless draft?
    raise Errors::InvalidState, I18n.t("app_errors.draw_elimination") unless elimination?
    raise Errors::InvalidState, I18n.t("app_errors.min_entries") if entries.count < 2

    transaction do
      BracketBuilder.new(self).draw(saved: false).each_with_index do |entry, i|
        entry&.update!(draw_position: i + 1)
      end
    end
    entries.reset
  end

  # Swaps what two positions of the draw hold (an entry or a bye)
  def swap_draw!(a, b)
    raise Errors::InvalidState, I18n.t("app_errors.draw_before_start") unless draft?
    raise Errors::InvalidState, I18n.t("app_errors.no_draw") unless drawn?

    size = BracketBuilder.bracket_size(entries.size)
    a, b = [ a, b ].map { |p| Integer(p, exception: false) }
    raise Errors::InvalidState, I18n.t("app_errors.draw_position", size:) unless [ a, b ].all? { |p| p&.between?(1, size) }
    return if a == b

    transaction do
      first, second = entries.find_by(draw_position: a), entries.find_by(draw_position: b)
      first&.update!(draw_position: b)
      second&.update!(draw_position: a)
    end
    entries.reset
  end

  # Back to drawing at the start
  def clear_draw!
    entries.where.not(draw_position: nil).update_all(draw_position: nil)
    entries.reset
  end

  # Back to draft, throwing away every fixture and match
  def reset!
    transaction do
      fixture_ids = fixtures.ids
      match_ids = Match.where(fixture_id: fixture_ids).ids
      PoolTable.where(current_match_id: match_ids).update_all(current_match_id: nil)
      MatchEvent.where(match_id: match_ids).delete_all
      MatchPlayer.where(match_id: match_ids).delete_all
      Match.where(id: match_ids).delete_all
      Fixture.where(id: fixture_ids).update_all(winner_to_id: nil, loser_to_id: nil)
      Fixture.where(id: fixture_ids).delete_all
      update!(status: "draft", ended_early: false)
    end
  end

  # Stops a running tournament now: live matches are abandoned (no winner)
  # and taken off their tables, unplayed matches are dropped and every
  # fixture still open is voided. Results already played are kept.
  def end_early!
    raise Errors::InvalidState, I18n.t("app_errors.tournament_not_running") unless status == "running"

    transaction do
      open = fixtures.where.not(status: %w[finished void]).includes(:matches).to_a
      open.flat_map(&:matches).each do |m|
        if m.live?
          m.update!(status: "finished", winner_side: nil, finished_at: Time.current)
          PoolTable.where(current_match_id: m.id).find_each { |t| t.update!(current_match: nil) }
        elsif m.scheduled?
          PoolTable.where(current_match_id: m.id).find_each { |t| t.update!(current_match: nil) }
          m.destroy!
        end
      end
      open.each { |f| f.update!(status: "void") }
      update!(status: "finished", ended_early: true)
    end
  end

  # Tables chosen for this tournament, in the order they were picked
  def pool_tables
    ids = Array(pool_table_ids)
    return [] if ids.empty?

    account.pool_tables.where(id: ids, active: true).sort_by { |t| ids.index(t.id) }
  end

  # A new match gets the first free chosen table, unless matches waiting
  # longer take them first (see auto_assign_unplaced!). Nothing happens when
  # no tables were chosen or the match already has a table.
  def auto_assign!(match)
    return if match.pool_table_id || !match.scheduled?

    auto_assign_unplaced!
  end

  # Gives the free chosen tables to the matches without a table, in the
  # order of the draw: each match goes to the first free table, in the order
  # the tables were picked. A table is free when nothing is being played or
  # waiting on it, so no table holds a queue. Matches left over get a table
  # as tables free up (Tournament.fill_free_tables!). A match whose players
  # already have a game on a table waits, so it can start once it has one.
  def auto_assign_unplaced!
    tables = pool_tables
    return if tables.empty?

    busy = Match.where(pool_table_id: tables.map(&:id), status: %w[scheduled live]).distinct.pluck(:pool_table_id)
    free = tables.reject { |t| busy.include?(t.id) }
    return if free.empty?

    busy_players = MatchPlayer.joins(:match).where(matches: { account_id: })
                              .where("matches.status = 'live' OR (matches.status = 'scheduled' AND matches.pool_table_id IS NOT NULL)")
                              .pluck(:player_id).to_set
    Match.where(fixture_id: fixtures.select(:id), status: "scheduled", pool_table_id: nil)
         .includes(:match_players).order(:fixture_id, :rubber_number, :id).each do |m|
      break if free.empty?

      player_ids = m.match_players.map(&:player_id)
      next if player_ids.any? { |id| busy_players.include?(id) }

      m.assign_to!(free.shift)
      busy_players.merge(player_ids)
    end
  end

  # Some table may have freed up: every running tournament of the account
  # gives its free tables to its next matches
  def self.fill_free_tables!(account)
    account.tournaments.where(status: "running").find_each(&:auto_assign_unplaced!)
  end

  # Archiving only hides the tournament from the list: a running one has to
  # end first, so no game is left in a table's queue.
  def archive!
    raise Errors::InvalidState, I18n.t("app_errors.archive_running") if status == "running"

    update!(archived_at: Time.current) unless archived_at
  end

  def unarchive!
    update!(archived_at: nil)
  end

  def check_finished!
    return unless status == "running"
    return if fixtures.where.not(status: %w[finished void]).exists?

    update!(status: "finished")
  end

  def public_stream
    "public:tournament:#{id}"
  end

  def winner_entry
    return unless status == "finished"
    # Stopped before the final: nobody won the bracket
    return if ended_early && elimination?

    case format
    when "round_robin" then Standings.new(self).rows.first&.dig(:entry)
    else fixtures.reject { |f| f.status == "void" }.max_by { |f| [ f.bracket == "grand_final" ? 1 : 0, f.round ] }&.winner_entry
    end
  end

  private

  def default_target
    self.target ||= game_type&.default_target
  end

  def game_type_available
    return if game_type.nil? || game_type.account_id.nil? || game_type.account_id == account_id

    errors.add(:game_type, :unavailable)
  end

  def normalize_pool_table_ids
    self.pool_table_ids = Array(pool_table_ids).map { |id| Integer(id, exception: false) }.compact.uniq
  end

  def pool_tables_valid
    return if pool_table_ids.empty?
    return if account && account.pool_tables.where(id: pool_table_ids).count == pool_table_ids.size

    errors.add(:pool_table_ids, :other_account)
  end

  def team_match_format_valid
    if !team_match_format.is_a?(Array) || team_match_format.empty?
      errors.add(:team_match_format, :no_rubbers)
    elsif (team_match_format - RUBBER_KINDS).any?
      errors.add(:team_match_format, :bad_rubbers)
    end
  end

  def broadcast_public
    ActionCable.server.broadcast(public_stream, { type: "tournament", id: })
  end

  def broadcast_tables
    PoolTable.where(current_match_id: Match.where(fixture_id: fixtures.select(:id)).select(:id)).find_each { |t| Broadcaster.table(t) }
  end
end
