# A YouTube live the club registers by hand. One camera may show several
# tables (each table is on one live at most), or each table may have its own.
# Clips of a match are stretches of the live of its table: see MatchClip.
class LiveStream < ApplicationRecord
  belongs_to :account
  has_many :pool_tables, dependent: :nullify
  has_many :match_clips, dependent: :nullify

  validates :name, :youtube_video_id, presence: true
  validates :delay_seconds, numericality: { only_integer: true }
  validate :tables_same_account

  # Seconds into the video showing what happened at time: the video starts at
  # started_at, and the live is delay_seconds behind the room
  def offset_at(time)
    (time - started_at - delay_seconds).to_i
  end

  # Clips can be cut from it: it has started and not ended
  def ready?
    youtube_video_id.present? && started_at.present? && ended_at.nil?
  end

  def url
    "https://www.youtube.com/watch?v=#{youtube_video_id}"
  end

  private

  def tables_same_account
    errors.add(:pool_tables, :other_account) if pool_tables.any? { |t| t.account_id != account_id }
  end
end
