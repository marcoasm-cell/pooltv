class PoolTable < ApplicationRecord
  include HasShotClock

  belongs_to :account
  belongs_to :current_match, class_name: "Match", optional: true
  has_many :matches, dependent: :nullify
  # The YouTube live showing it, if any (one live may show several tables)
  belongs_to :live_stream, optional: true
  # Shots the tracker saw on it (see MatchShot)
  has_many :match_shots, dependent: :delete_all

  has_secure_token :overlay_token, length: 32
  # Key of the public referee page (QR code): scores this table's games, nothing else
  has_secure_token :referee_token, length: 32

  validates :name, presence: true
  validate :live_stream_same_account
  validate :calibration_shape

  after_commit :broadcast, on: %i[create update]

  def overlay_config
    account.overlay_config.merge(overlay_settings || {})
  end

  # Matches put on this table by hand, waiting to be played, in order
  def queue
    matches.where(status: "scheduled").order(:queue_position, :id)
  end

  # Games without a table of the running tournaments that chose this one: any
  # of their tables may play them
  def open_matches
    return Match.none unless active

    tournaments = Tournament.where(account_id:, status: "running").where("pool_table_ids @> ?", [ id ].to_json)
    Match.where(status: "scheduled", pool_table_id: nil, fixture_id: Fixture.where(tournament_id: tournaments.select(:id)).select(:id))
         .order(:fixture_id, :rubber_number, :id)
  end

  # What to play next here, the first being the suggestion: the matches put on
  # this table, then the open ones in the order of the draw, leaving for last
  # those that cannot start now (a player in another game, no lineup yet)
  def upcoming
    open = open_matches.includes(:match_players).to_a
    return queue.to_a if open.empty?

    busy = MatchPlayer.joins(:match).where(matches: { account_id:, status: "live" }).pluck(:player_id).to_set
    ready, waiting = open.partition do |m|
      m.lineup_complete? && m.match_players.none? { |mp| busy.include?(mp.player_id) }
    end
    queue.to_a + ready + waiting
  end

  # The tracker can follow the balls: the 4 corners of the cloth are known
  def calibrated? = calibration.present?

  # calibration: { "corners" => [[x, y] x 4] as fractions of the frame (0..1),
  # "table_cm" => [length, width] of the playing area (optional, 224 x 112 by default),
  # "video_id", "at" => the frame it was set on (for showing it again) }
  def calibration=(value)
    value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
    value = value.to_h.deep_stringify_keys if value.respond_to?(:to_h) && value.present?
    if value.is_a?(Hash)
      value = value.slice("corners", "table_cm", "video_id", "at")
      value["corners"] = Array(value["corners"]).map { |pt| Array(pt).map { |c| Float(c, exception: false) } }
      value["table_cm"] = Array(value["table_cm"]).map { |c| Float(c, exception: false) } if value.key?("table_cm")
    end
    super(value.presence)
  end

  def broadcast_stream
    "table:#{id}"
  end

  def broadcast
    Broadcaster.table(self)
  end

  private

  def calibration_shape
    return if calibration.nil?

    corners = calibration["corners"]
    valid = corners.is_a?(Array) && corners.size == 4 &&
            corners.all? { |pt| pt.is_a?(Array) && pt.size == 2 && pt.all? { |c| c.is_a?(Numeric) && c.between?(0, 1) } }
    sizes = calibration["table_cm"]
    valid &&= sizes.nil? || (sizes.is_a?(Array) && sizes.size == 2 && sizes.all? { |c| c.is_a?(Numeric) && c.positive? })
    errors.add(:calibration, :invalid) unless valid
  end

  def live_stream_same_account
    errors.add(:live_stream, :other_account) if live_stream && live_stream.account_id != account_id
  end
end
