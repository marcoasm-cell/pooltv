class PoolTable < ApplicationRecord
  include HasShotClock

  belongs_to :account
  belongs_to :current_match, class_name: "Match", optional: true
  has_many :matches, dependent: :nullify
  # The YouTube live showing it, if any (one live may show several tables)
  belongs_to :live_stream, optional: true

  has_secure_token :overlay_token, length: 32

  validates :name, presence: true
  validate :live_stream_same_account

  after_commit :broadcast, on: %i[create update]

  def overlay_config
    account.overlay_config.merge(overlay_settings || {})
  end

  # Matches waiting to be played on this table, in order
  def queue
    matches.where(status: "scheduled").order(:queue_position, :id)
  end

  def broadcast_stream
    "table:#{id}"
  end

  def broadcast
    Broadcaster.table(self)
  end

  private

  def live_stream_same_account
    errors.add(:live_stream, :other_account) if live_stream && live_stream.account_id != account_id
  end
end
