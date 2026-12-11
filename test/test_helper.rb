ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

class ActiveSupport::TestCase
  # Run tests sequentially with SQLite to avoid lock contention
  parallelize(workers: 1)
end
