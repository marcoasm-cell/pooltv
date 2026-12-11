# The ball tracking service (tracker/ in the repo): see Tracker::Client
module Tracker
  # The client in use; tests put a fake one here
  mattr_accessor :client_override
  def self.client = client_override || Client.new
end
