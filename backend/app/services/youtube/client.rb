require "net/http"

module Youtube
  # Reads a channel's live streams from YouTube:
  #   - the channel's public feed (free, no key) gives its latest videos, live
  #     streams included
  #   - the Data API (videos.list, 1 unit of the daily quota for up to 50 videos)
  #     says which of them are on air
  # The key comes from YOUTUBE_API_KEY or credentials (youtube.api_key).
  # The parse_* methods are separate so tests can run them on saved answers.
  class Client
    API = "https://www.googleapis.com/youtube/v3/".freeze
    FEED = "https://www.youtube.com/feeds/videos.xml".freeze
    CHANNEL_ID = /\bUC[\w-]{22}\b/

    def self.api_key
      ENV["YOUTUBE_API_KEY"].presence || Rails.application.credentials.dig(:youtube, :api_key).presence
    end

    def self.configured? = api_key.present?

    # What the club typed: a channel link, an @handle or a channel id
    # => [:id, "UC..."] or [:handle, "@name"], nil when it is none of them
    def self.parse_channel_input(input)
      text = input.to_s.strip
      return if text.empty?
      return [ :id, text[CHANNEL_ID] ] if text.match?(CHANNEL_ID)

      handle = text[%r{youtube\.com/(@[^/?#\s]+)}, 1] || text[/\A@?([\w.\-·]+)\z/, 0]
      return unless handle

      [ :handle, "@#{URI.decode_www_form_component(handle).delete_prefix("@")}" ]
    end

    # The channel of what the club typed: { id:, name: }, nil when there is none
    def channel(input)
      kind, value = self.class.parse_channel_input(input)
      return unless kind

      query = kind == :id ? { id: value } : { forHandle: value }
      item = api("channels", part: "snippet", **query)["items"]&.first
      item && { id: item["id"], name: item.dig("snippet", "title") }
    end

    # Latest videos of a channel, live streams included: [{ id:, published: Time }]
    def feed(channel_id)
      self.class.parse_feed(get(URI("#{FEED}?channel_id=#{URI.encode_www_form_component(channel_id)}")).body)
    end

    # The videos among ids that are on air: [{ id:, title:, started_at: }]
    def live_videos(ids)
      return [] if ids.empty?

      self.class.parse_live_videos(api("videos", part: "snippet,liveStreamingDetails", id: ids.first(50).join(",")))
    end

    def self.parse_feed(xml)
      doc = Nokogiri::XML(xml)
      ns = { "a" => "http://www.w3.org/2005/Atom", "yt" => "http://www.youtube.com/xml/schemas/2015" }
      doc.xpath("//a:entry", ns).filter_map do |entry|
        id = entry.at_xpath("yt:videoId", ns)&.text
        next if id.blank?

        published = entry.at_xpath("a:published", ns)&.text
        { id:, published: (Time.iso8601(published) rescue nil) }
      end
    end

    def self.parse_live_videos(data)
      Array(data["items"]).filter_map do |item|
        details = item["liveStreamingDetails"] || {}
        next unless item.dig("snippet", "liveBroadcastContent") == "live" && details["actualEndTime"].blank?

        started = details["actualStartTime"]
        { id: item["id"], title: item.dig("snippet", "title"), started_at: (Time.iso8601(started) rescue nil) }
      end
    end

    private

    def api(path, **params)
      key = self.class.api_key
      raise Errors::YoutubeUnavailable, I18n.t("app_errors.youtube_no_key") unless key

      JSON.parse(get(URI("#{API}#{path}?#{URI.encode_www_form(params.merge(key:))}")).body)
    rescue JSON::ParserError
      raise Errors::YoutubeUnavailable, I18n.t("app_errors.youtube_unavailable")
    end

    def get(uri)
      req = Net::HTTP::Get.new(uri)
      req["User-Agent"] = "PoolTV/1.0"
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { _1.request(req) }
      unless res.is_a?(Net::HTTPSuccess)
        # Never log the query: it holds the API key
        Rails.logger.warn("YouTube request failed: #{uri.host}#{uri.path} -> HTTP #{res.code}")
        raise Errors::YoutubeUnavailable, I18n.t("app_errors.youtube_unavailable")
      end
      res.body&.force_encoding(Encoding::UTF_8)
      res
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => e
      Rails.logger.warn("YouTube request failed: #{e.class}: #{e.message.gsub(/key=[^&\s]+/, "key=…")}")
      raise Errors::YoutubeUnavailable, I18n.t("app_errors.youtube_unavailable")
    end
  end
end
