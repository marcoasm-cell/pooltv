module Errors
  # YouTube did not answer, or the API key is missing or over its quota
  class YoutubeUnavailable < StandardError; end
end
