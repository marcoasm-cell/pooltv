module Youtube
  # Keeps account.live_streams in step with what is on air on the club's channel.
  # Only videos published lately (plus the ones already live) are asked about,
  # so a channel with nothing new costs no API quota at all.
  class LiveChecker
    RECENT = 3.days

    def initialize(account, client: Client.new)
      @account = account
      @client = client
    end

    # Returns true when the streams changed (the tables were then broadcast)
    def check!
      return clear! unless @account.youtube_channel_id

      known = @account.live_streams.to_a
      recent = @client.feed(@account.youtube_channel_id)
                 .select { |v| v[:published].nil? || v[:published] > RECENT.ago }
                 .map { _1[:id] }
      candidates = (known.map(&:video_id) + recent).uniq
      lives = @client.live_videos(candidates)

      changed = false
      LiveStream.transaction do
        gone = known.reject { |s| lives.any? { _1[:id] == s.video_id } }
        changed ||= gone.any?
        gone.each(&:destroy!)
        lives.each do |v|
          stream = known.find { _1.video_id == v[:id] } || @account.live_streams.new(video_id: v[:id])
          stream.assign_attributes(title: v[:title], started_at: v[:started_at])
          changed ||= stream.changed?
          stream.save!
        end
        @account.update_columns(youtube_checked_at: Time.current)
      end
      broadcast if changed
      changed
    end

    # No channel: nothing is live
    def clear!
      return false unless @account.live_streams.exists?

      @account.live_streams.delete_all
      broadcast
      true
    end

    private

    def broadcast
      @account.pool_tables.reload.each(&:broadcast)
    end
  end
end
