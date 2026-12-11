# Asks the tracker for a shot's trajectories and keeps them (see MatchShot#analyse!)
class ShotAnalysisJob < ApplicationJob
  queue_as :default

  # Analyses at once (TRACKER_ANALYSES): each one keeps the tracker busy ~10 s and takes
  # ~25 s of CPU, and the tracker must keep up with watching the lives. The others wait.
  limits_concurrency to: ENV.fetch("TRACKER_ANALYSES", "2").to_i, key: ->(*) { "tracker_analysis" }, duration: 5.minutes

  # An automatic analysis (a watched live's shot) still waiting after this is given up:
  # the queue is behind, and the newer shots matter more (TRACKER_AUTO_MAX_AGE_SECONDS)
  def self.auto_max_age = ENV.fetch("TRACKER_AUTO_MAX_AGE_SECONDS", "60").to_f.seconds

  def perform(shot_id, auto: false)
    shot = MatchShot.find_by(id: shot_id)
    return unless shot&.status == "analysing"
    return shot.skip_analysis! if auto && shot.created_at < self.class.auto_max_age.ago

    result = Tracker.client.analyse(shot.youtube_video_id, start: shot.start_seconds, finish: shot.end_seconds,
                                                           calibration: shot.tracker_calibration)
    shot.store_analysis!(result)
  rescue Errors::TrackerUnavailable => e
    shot&.fail_analysis!(e.message)
  end
end
