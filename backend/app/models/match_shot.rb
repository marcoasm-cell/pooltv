# A shot the tracker saw on a table's video (see tracker/): when it happened, in seconds
# of the YouTube video like a clip, and, once analysed, the path of every ball that moved.
#
# Shots come from two places:
#   live - the tracker watches the lives on air (light mode) and reports each shot's
#          start/end as wall-clock times; they become video seconds here
#   lab  - the shot finder of the test page scans a stretch of a recorded video
# The trajectories are worked out only when someone asks (analyse!), then kept.
class MatchShot < ApplicationRecord
  STATUSES = %w[detected analysing ready failed empty].freeze
  SOURCES = %w[live lab].freeze
  # A break moves this many balls or more: the first shot of a game
  BREAK_BALLS = 5
  # Seconds the tracker's picture of a live is behind the room, on top of what YouTube
  # reports as the start; tuned in the pilot (TRACKER_LATENCY_SECONDS)
  def self.latency = ENV.fetch("TRACKER_LATENCY_SECONDS", "0").to_f

  belongs_to :account
  belongs_to :pool_table
  belongs_to :match, optional: true
  belongs_to :live_stream, optional: true

  validates :youtube_video_id, presence: true
  validates :start_seconds, :end_seconds, numericality: { greater_than_or_equal_to: 0 }
  validates :status, inclusion: { in: STATUSES }
  validates :source, inclusion: { in: SOURCES }
  validate :ends_after_start

  scope :visible, -> { where(hidden: false) }
  scope :chronological, -> { order(:start_seconds, :id) }

  # A shot reported by the tracker while watching a live: seen_from/seen_to are the
  # wall-clock times it saw the shot start and end
  def self.from_live!(table:, live:, seen_from:, seen_to:, moving_balls: 0)
    raise Errors::InvalidState, "live #{live.id} has not started" unless live.started_at

    start = video_seconds(live, seen_from)
    finish = [ video_seconds(live, seen_to), start + 0.1 ].max
    match = table.current_match if table.current_match&.live?
    shot = create!(account: table.account, pool_table: table, live_stream: live, match:,
                   youtube_video_id: live.youtube_video_id, source: "live", seen_at: seen_from,
                   start_seconds: start, end_seconds: finish, moving_balls: moving_balls.to_i)
    shot.hide_if_between_games!
    shot.auto_analyse!
    shot
  end

  # A live's shot is analysed at once only while someone is watching the live's shots, and
  # not the hidden ones (players racking between games): each analysis costs ~25 s of CPU
  def auto_analyse!
    return unless source == "live" && !hidden && analysable? && live_stream&.shots_watched?

    analyse!(auto: true)
  end

  # Seconds to wait before analysing a live's shot: the video must have the second and a
  # half after the shot that the tracker reads too (TRACKER_AUTO_DELAY_SECONDS)
  def self.auto_delay = ENV.fetch("TRACKER_AUTO_DELAY_SECONDS", "5").to_f.seconds

  # Second of the live's video showing what the tracker saw at wall-clock time `time`
  def self.video_seconds(live, time)
    [ (time - live.started_at - latency).round(2), 0 ].max
  end

  def break? = moving_balls >= BREAK_BALLS

  # Between the end of a game (a rack won) and the next break the players collect the
  # balls and rack them: the tracker sees hands moving balls everywhere. Those shots are
  # kept, hidden.
  def hide_if_between_games!
    return unless match && seen_at && !break?

    won = match.match_events.active.where(frame: false).where(created_at: ..seen_at).last
    return unless won

    broke = pool_table.match_shots.where(seen_at: won.created_at..seen_at).where(moving_balls: BREAK_BALLS..).where.not(id:).exists?
    update!(hidden: true, hidden_reason: "between_games") unless broke
  end

  # The tracker's calibration of the table, as it expects it
  def tracker_calibration = pool_table.calibration

  def analysable? = pool_table.calibrated?

  # Asks for the trajectories (in the background); nothing to do when they are there.
  # auto: asked by no one (a watched live's shot), given up if it waits too long
  def analyse!(auto: false)
    raise Errors::InvalidState, I18n.t("app_errors.table_not_calibrated", table: pool_table.name) unless analysable?
    return self if status.in?(%w[ready analysing])

    update!(status: "analysing", error: nil)
    if auto
      ShotAnalysisJob.set(wait: self.class.auto_delay).perform_later(id, auto: true)
    else
      ShotAnalysisJob.perform_later(id)
    end
    broadcast
    self
  end

  # The tracker's answer to analyse: start/end are the shot's own (the light mode's were rough)
  def store_analysis!(result)
    balls = Array(result["balls"])
    attrs = { trajectory: result.slice("balls", "covers", "table_cm", "fps", "cpu_s", "wall_s"), error: nil,
              status: result["found"] && balls.any? ? "ready" : "empty" }
    if result["found"]
      attrs[:start_seconds] = result["start"].to_f.round(2)
      attrs[:end_seconds] = [ result["end"].to_f, result["start"].to_f + 0.1 ].max.round(2)
    end
    update!(attrs)
    broadcast
  end

  # An automatic analysis that waited too long in the queue: left for someone to ask for
  def skip_analysis!
    update!(status: "detected")
    broadcast
  end

  def fail_analysis!(message)
    update!(status: "failed", error: message.to_s.truncate(250))
    broadcast
  end

  def broadcast
    ActionCable.server.broadcast(account.broadcast_stream, { type: "shot", shot: ShotSerializer.call(self) })
  end

  private

  def ends_after_start
    errors.add(:end_seconds, :greater_than, count: start_seconds) if start_seconds && end_seconds && end_seconds <= start_seconds
  end
end
