require "net/http"

module Tracker
  # Calls to the tracker service (tracker/ in the repo, "tracker" in docker compose):
  # frames of a video, corners of a table, a shot's trajectories, the shot finder.
  # TRACKER_URL and TRACKER_TOKEN come from the environment; without a token the
  # tracking is off. Failures raise Errors::TrackerUnavailable.
  class Client
    def self.url = ENV.fetch("TRACKER_URL", "http://localhost:8000")
    def self.token = ENV["TRACKER_TOKEN"].presence
    def self.configured? = token.present?

    # JPEG of second `at` of a video (nil: the current frame of a live)
    def snapshot(video_id, at: nil)
      post("/snapshot", { video_id:, at: }, timeout: 60, json: false)
    end

    # The cloth's corners found in a frame: [[x, y] x 4] as fractions of the frame
    def corners(video_id, at: nil, roi: nil)
      post("/corners", { video_id:, at:, roi: }, timeout: 60)["corners"]
    end

    # The balls' paths of the shot between start and end (blocks for ~10-20 s)
    def analyse(video_id, start:, finish:, calibration:)
      post("/analyse", { video_id:, start:, end: finish, calibration: }, timeout: 180)
    end

    # Starts the shot finder on a stretch of a recorded video; shots and progress come
    # back to Api::Internal::TrackerController
    def scan(scan_id:, video_id:, from:, to:, tables:)
      post("/scan", { scan_id:, video_id:, from:, to:, tables: }, timeout: 15)
    end

    private

    def post(path, body, timeout:, json: true)
      raise Errors::TrackerUnavailable, I18n.t("app_errors.tracker_off") unless self.class.configured?

      uri = URI.join(self.class.url, path)
      req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{self.class.token}")
      req.body = body.to_json
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: timeout) { |http| http.request(req) }
      unless res.is_a?(Net::HTTPSuccess)
        message = (JSON.parse(res.body)["error"] rescue nil) || "HTTP #{res.code}"
        raise Errors::TrackerUnavailable, I18n.t("app_errors.tracker_unavailable", error: message)
      end
      json ? JSON.parse(res.body) : res.body
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, IOError, JSON::ParserError => e
      raise Errors::TrackerUnavailable, I18n.t("app_errors.tracker_unavailable", error: e.message)
    end
  end
end
