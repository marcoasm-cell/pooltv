# A play of a match: a stretch of a YouTube video (see MatchClip)
module ClipSerializer
  module_function

  def call(clip)
    clip.slice(:id, :title, :youtube_video_id, :start_seconds, :end_seconds, :source, :created_at)
  end
end
