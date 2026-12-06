# Shot clock of a table: the time a player has for each shot. Kept on the
# server so every device at the table and the overlays show the same clock.
#
# Stored in pool_tables.shot_clock (jsonb):
#   on        - shown on the scoring screen and the overlays
#   seconds   - time per shot
#   running   - counting down
#   ends_at   - while running: when the time runs out (ms since the epoch)
#   left_ms   - while stopped: the time left
#   full_ms   - what the bar shows as full (grows with an extension)
#   used_ext  - sides that used their extension in this rack
#   rack      - the rack the extensions belong to (see #shot_clock_scored!)
#
# Changes skip the table's own callbacks and go out as a small
# { type: "shot_clock" } message instead of the whole table.
module HasShotClock
  extend ActiveSupport::Concern

  SHOT_CLOCK_DURATIONS = [ 30, 35, 45, 60 ].freeze
  SHOT_CLOCK_OPS = %w[on off duration restart pause resume extend].freeze

  # What the clients get: the time left right now, so they need not share our clock
  def shot_clock_state
    s = shot_clock_data
    left = s["running"] ? [ s["ends_at"] - now_ms, 0 ].max : s["left_ms"]
    {
      on: s["on"], seconds: s["seconds"], running: s["running"] && left.positive?,
      remaining_ms: left.round, full_ms: s["full_ms"], used_ext: s["used_ext"]
    }
  end

  # A scorer's tap: op is one of SHOT_CLOCK_OPS
  def shot_clock_op!(op, seconds: nil, side: nil)
    raise ArgumentError, I18n.t("app_errors.unknown_side", side:) if op == "extend" && !side.in?(Match::SIDES)

    change_shot_clock! do |s|
      case op
      when "on" then s["on"] = true
      when "off" then s.merge!("on" => false, "running" => false, "left_ms" => s["seconds"] * 1000, "full_ms" => s["seconds"] * 1000)
      when "duration"
        n = seconds.to_i
        if n.in?(SHOT_CLOCK_DURATIONS)
          s.merge!("seconds" => n, "running" => false, "left_ms" => n * 1000, "full_ms" => n * 1000)
        end
      when "restart"
        full = s["seconds"] * 1000
        s.merge!("running" => true, "ends_at" => now_ms + full, "full_ms" => full)
      when "pause"
        s.merge!("running" => false, "left_ms" => [ s["ends_at"] - now_ms, 0 ].max) if s["running"]
      when "resume"
        s.merge!("running" => true, "ends_at" => now_ms + s["left_ms"]) if !s["running"] && s["left_ms"].positive?
      when "extend"
        unless s["used_ext"].include?(side)
          ext = s["seconds"] * 1000 # an extension adds one full shot time
          s["used_ext"] += [ side ]
          if s["running"]
            s["ends_at"] += ext
            s["full_ms"] = [ s["full_ms"], s["ends_at"] - now_ms ].max
          else
            s["left_ms"] += ext
            s["full_ms"] = [ s["full_ms"], s["left_ms"] ].max
          end
        end
      end
    end
  end

  # The score changed (or a match started here): the shot ended, so the clock
  # stops at full time; in a new rack each side gets its extension back
  # (points games: once per game).
  def shot_clock_scored!(match)
    return unless shot_clock_data["on"]

    rack = match.points_mode? ? match.id.to_s : "#{match.id}:#{match.home_score + match.away_score}"
    change_shot_clock! do |s|
      full = s["seconds"] * 1000
      s.merge!("running" => false, "left_ms" => full, "full_ms" => full)
      s.merge!("rack" => rack, "used_ext" => []) if s["rack"] != rack
    end
  end

  private

  def shot_clock_data
    full = 30_000
    { "on" => false, "seconds" => 30, "running" => false, "ends_at" => 0, "left_ms" => full,
      "full_ms" => full, "used_ext" => [], "rack" => nil }.merge(shot_clock || {})
  end

  def change_shot_clock!
    with_lock do
      s = shot_clock_data
      yield s
      update_column(:shot_clock, s)
    end
    Broadcaster.shot_clock(self)
    self
  end

  def now_ms = (Time.current.to_r * 1000).to_i
end
