# A YouTube live as the club's admins manage it
module LiveStreamSerializer
  module_function

  def call(live)
    {
      id: live.id, name: live.name, youtube_video_id: live.youtube_video_id, url: live.url,
      started_at: live.started_at, delay_seconds: live.delay_seconds, ended_at: live.ended_at,
      ready: live.ready?, pool_table_ids: live.pool_tables.map(&:id).sort
    }
  end
end
