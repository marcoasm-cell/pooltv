# Every minute (config/recurring.yml): looks for live streams on each club's
# YouTube channel. A club playing (a live match) or already on air is checked
# every minute; the others every 10 minutes, to spare the API quota.
# A failure in one account is logged and does not stop the others.
class YoutubeLiveJob < ApplicationJob
  queue_as :default

  BUSY_EVERY = 1.minute
  IDLE_EVERY = 10.minutes

  def perform(client: Youtube::Client.new)
    return unless Youtube::Client.configured?

    Account.where.not(youtube_channel_id: nil).find_each do |account|
      next unless due?(account)

      Youtube::LiveChecker.new(account, client:).check!
    rescue StandardError => e
      Rails.logger.error("[YoutubeLiveJob] account #{account.id} failed: #{e.class}: #{e.message}")
    end
  end

  private

  def due?(account)
    last = account.youtube_checked_at
    return true unless last

    busy = account.live_streams.exists? || account.matches.where(status: "live").exists?
    # A few seconds of slack so a check every minute is not skipped by a hair
    last < (busy ? BUSY_EVERY : IDLE_EVERY).ago + 5.seconds
  end
end
