# A shot seen by the tracker (see MatchShot); trajectory only once analysed
module ShotSerializer
  module_function

  def call(shot, trajectory: true)
    data = shot.slice(:id, :pool_table_id, :match_id, :live_stream_id, :youtube_video_id, :start_seconds, :end_seconds,
                      :source, :scan_id, :moving_balls, :status, :error, :hidden, :hidden_reason, :seen_at, :created_at)
    data[:trajectory] = shot.trajectory if trajectory
    data
  end
end
