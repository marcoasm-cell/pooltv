# A play of a match: a stretch (start..end seconds) of a YouTube video. No
# video is kept here; the public pages embed YouTube's player.
# The video id is copied from the live, so the clip still plays once the live
# is changed or deleted.
class MatchClip < ApplicationRecord
  SOURCES = %w[manual auto].freeze
  # Seconds kept before and after the moment of a clip
  BEFORE = 30
  AFTER = 5
  AUTO_BEFORE = 25
  AUTO_AFTER = 5

  belongs_to :match
  belongs_to :live_stream, optional: true
  belongs_to :match_event, optional: true
  belongs_to :user, optional: true

  validates :youtube_video_id, presence: true
  validates :start_seconds, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :end_seconds, numericality: { only_integer: true }
  validates :source, inclusion: { in: SOURCES }
  validate :ends_after_start

  # Clip of what just happened on the match's table: before seconds before
  # now, after seconds after. Fails unless the table is on a ready live.
  def self.cut!(match, before: BEFORE, after: AFTER, time: Time.current, **attrs)
    live = match.pool_table&.live_stream
    raise Errors::InvalidState, I18n.t("app_errors.clip_no_live") unless live
    raise Errors::InvalidState, I18n.t("app_errors.clip_live_not_ready") unless live.ready?

    offset = live.offset_at(time)
    match.match_clips.create!(live_stream: live, youtube_video_id: live.youtube_video_id,
                              start_seconds: [ 0, offset - before.to_i ].max, end_seconds: offset + after.to_i, **attrs)
  end

  # The clip of a rack won, when the club has auto clips on and the table is
  # on a ready live; nil otherwise. Never in the way of the score: a clip that
  # cannot be cut (e.g. a start time in the future) is just left out.
  # Racks and frames won only: snooker's frame points (frame: true events) and
  # points games would give a clip per shot.
  def self.auto_for(match, event)
    return if event.frame || match.points_mode? || !ActiveModel::Type::Boolean.new.cast(match.account.overlay_config["auto_clips"])
    return unless match.pool_table&.live_stream&.ready?

    cut!(match, before: AUTO_BEFORE, after: AUTO_AFTER, time: event.created_at, source: "auto", match_event: event,
                user: event.user, title: "Rack #{match.home_score + match.away_score}")
  rescue ActiveRecord::RecordInvalid => e
    Rails.logger.warn("[MatchClip.auto_for] match #{match.id}: #{e.message}")
    nil
  end

  private

  def ends_after_start
    errors.add(:end_seconds, :greater_than, count: start_seconds) if start_seconds && end_seconds && end_seconds <= start_seconds
  end
end
