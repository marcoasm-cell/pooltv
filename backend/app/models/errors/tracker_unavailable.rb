module Errors
  # The tracker service (ball tracking) is off, or did not answer
  class TrackerUnavailable < StandardError; end
end
