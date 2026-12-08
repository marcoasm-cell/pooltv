require "net/http"

module Youtube
  # What Pool TV asks YouTube about a live: when it really started and ended
  # (Data API videos.list, 1 unit of the daily quota). The key comes from
  # YOUTUBE_API_KEY. Nothing here raises: without a key, or when YouTube does
  # not answer, live_details is nil and the club types the start time itself.
  # parse_live_details is separate so tests can run it on a saved answer.
  class Client
    API = "https://www.googleapis.com/youtube/v3/videos".freeze
    VIDEO_ID = /\A[\w-]{11}\z/
    # watch?v=ID, youtu.be/ID, /live/ID, /shorts/ID, /embed/ID
    URL_PATTERNS = [
      %r{[?&]v=([\w-]{11})(?![\w-])},
      %r{youtu\.be/([\w-]{11})(?![\w-])},
      %r{youtube(?:-nocookie)?\.com/(?:live|shorts|embed|v)/([\w-]{11})(?![\w-])}
    ].freeze

    def self.api_key = ENV["YOUTUBE_API_KEY"].presence
    def self.configured? = api_key.present?

    # The video id in a YouTube link, or the id itself; nil when there is none
    def self.video_id_from(url)
      text = url.to_s.strip
      return if text.empty?
      return text if text.match?(VIDEO_ID)
      return unless text.match?(%r{\A(?:https?://)?(?:[\w-]+\.)*(?:youtube(?:-nocookie)?\.com|youtu\.be)/}i)

      URL_PATTERNS.each do |pattern|
        id = text[pattern, 1]
        return id if id
      end
      nil
    end

    # { title:, actual_start_time:, actual_end_time: } (times may be nil), or nil
    # when there is no key, YouTube fails or the video does not exist
    def live_details(video_id)
      key = self.class.api_key
      return unless key && video_id.to_s.match?(VIDEO_ID)

      uri = URI("#{API}?#{URI.encode_www_form(part: "snippet,liveStreamingDetails", id: video_id, key:)}")
      body = get(uri)
      body && self.class.parse_live_details(JSON.parse(body))
    rescue JSON::ParserError
      nil
    end

    def self.parse_live_details(data)
      item = Array(data["items"]).first
      return unless item

      details = item["liveStreamingDetails"] || {}
      {
        title: item.dig("snippet", "title"),
        actual_start_time: time(details["actualStartTime"]),
        actual_end_time: time(details["actualEndTime"])
      }
    end

    def self.time(value)
      value.present? ? Time.iso8601(value) : nil
    rescue ArgumentError
      nil
    end

    private

    def get(uri)
      req = Net::HTTP::Get.new(uri)
      req["User-Agent"] = "PoolTV/1.0"
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { _1.request(req) }
      unless res.is_a?(Net::HTTPSuccess)
        # Never log the query: it holds the API key
        Rails.logger.warn("YouTube request failed: #{uri.host}#{uri.path} -> HTTP #{res.code}")
        return
      end
      res.body&.force_encoding(Encoding::UTF_8)
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, IOError => e
      Rails.logger.warn("YouTube request failed: #{e.class}: #{e.message.gsub(/key=[^&\s]+/, "key=…")}")
      nil
    end
  end
end
