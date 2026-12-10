# frozen_string_literal: true

# Boots the app (what config/environment.rb does) with the tracker attached before
# any initializer runs. Executed via `bundle exec ruby`, see BootCapture.boot_command.
require "deprecation_tracker"
require "deprecation_tracker/boot_capture"

app_root = ENV["DEPRECATION_BOOT_APP_ROOT"] || Dir.pwd
application_path = File.expand_path(File.join(app_root, "config", "application"))

unless File.exist?("#{application_path}.rb")
  STDERR.puts "deprecations boot: no config/application.rb under #{app_root}. Run this from a Rails app root."
  exit DeprecationTracker::BootCapture::NO_APP_EXIT
end

# Rails.root does not exist yet for warnings emitted while gems load.
transform_message = lambda do |message|
  if defined?(Rails) && Rails.respond_to?(:root) && Rails.root
    message.gsub("#{Rails.root}/", "")
  else
    message
  end
end

tracker = DeprecationTracker.new(ENV.fetch(DeprecationTracker::BootCapture::OUTPUT_ENV), transform_message, :save)
tracker.bucket = "boot"
# Kernel#warn also carries unrelated noise at boot (e.g. RubyGems plugin errors).
DeprecationTracker::KernelWarnTracker.callbacks << lambda { |message| tracker.add(message) if message.to_s =~ /deprecat/i }
collector = lambda { |message, _callstack = nil, _deprecation_horizon = nil, _gem_name = nil| tracker.add(message) }

require application_path

application = Rails.application

install_collector = lambda do
  if defined?(Rails.application.deprecators)
    application.deprecators.silenced = false
    application.deprecators.behavior = [:stderr, collector]
    application.deprecators.disallowed_behavior = [:stderr, collector]
  elsif defined?(ActiveSupport) && defined?(ActiveSupport::Deprecation)
    ActiveSupport::Deprecation.silenced = false
    ActiveSupport::Deprecation.behavior = [:stderr, collector]
    if ActiveSupport::Deprecation.respond_to?(:disallowed_behavior=)
      ActiveSupport::Deprecation.disallowed_behavior = [:stderr, collector]
    end
  end
end

# Covers config/environments and Rails bootstrap, which run before any initializer below.
install_collector.call

# Record deprecations even if the app silences them or sets them to :raise.
application.config.active_support.report_deprecations = true
application.config.active_support.deprecation = [:stderr, collector]
application.config.active_support.disallowed_deprecation = [:stderr, collector]

# Rails applies the app's deprecation config in active_support.deprecation_behavior,
# which replaces the collector, and set_configs can warn right after it.
module DeprecationTracker::BootCapture::Collector
  class Railtie < Rails::Railtie
    initializer "deprecation_tracker.boot_capture", :after => "active_support.deprecation_behavior", :before => "active_support.set_configs" do
      DeprecationTracker::BootCapture::Collector.install.call
    end
  end

  def self.install
    @install
  end

  def self.install=(callable)
    @install = callable
  end
end
DeprecationTracker::BootCapture::Collector.install = install_collector

# And again after config/initializers, for both eager and lazy loading environments.
ActiveSupport.on_load(:before_eager_load) { install_collector.call }

require File.join(app_root, "config", "environment")

install_collector.call

application.eager_load!
tracker.after_run
