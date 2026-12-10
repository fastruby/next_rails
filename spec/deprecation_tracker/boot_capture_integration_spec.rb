# frozen_string_literal: true

require "spec_helper"

require "tmpdir"
require "fileutils"
require "open3"
require_relative "../../lib/deprecation_tracker/boot_capture"

# Runs only under gemfiles/rails_*.gemfile, Rails is not a dependency of this gem.
RSpec.describe "#{DeprecationTracker::BootCapture} booting a Rails app" do
  before do
    skip "railties is not installed on this Ruby" unless rails_available?
  end

  # Requiring Rails here would leak into the other specs.
  def rails_available?
    Gem::Specification.find_all_by_name("railties").any?
  end

  def write_app(dir)
    write(dir, "config/application.rb", <<-RUBY)
require "rails"
require "active_support/all"

warn "DEPRECATION WARNING: emitted while loading the app"
warn "an unrelated warning while loading the app"

module BootApp
  DEPRECATOR = ActiveSupport::Deprecation.new("9.9", "BootApp")

  def ActiveSupport.boot_app_legacy_option=(_value)
    BootApp::DEPRECATOR.warn("emitted while applying config")
  end

  class Application < Rails::Application
    config.root = File.expand_path("..", __dir__)
    config.eager_load = false
    config.eager_load_paths << File.expand_path("../app/models", __dir__)
    config.secret_key_base = "boot-capture-fixture"
    config.active_support.boot_app_legacy_option = true

    deprecators[:boot_app] = DEPRECATOR if respond_to?(:deprecators)
  end
end
    RUBY

    write(dir, "config/environment.rb", <<-RUBY)
require_relative "application"
Rails.application.initialize!
    RUBY

    write(dir, "config/environments/test.rb", <<-RUBY)
Rails.application.configure do
  config.active_support.deprecation = :stderr
end

BootApp::DEPRECATOR.warn("emitted from the environment config")
    RUBY

    write(dir, "config/initializers/emit_deprecation.rb", <<-RUBY)
BootApp::DEPRECATOR.warn("emitted from an initializer")
    RUBY

    write(dir, "app/models/legacy_thing.rb", <<-RUBY)
class LegacyThing
  BootApp::DEPRECATOR.warn("emitted from a class body in \#{Rails.root}/app/models/legacy_thing.rb")
end
    RUBY
  end

  def write(dir, relative, contents)
    path = File.join(dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
  end

  def capture_boot(app_root)
    Dir.mktmpdir("boot-capture-out") do |out_dir|
      output_path = File.join(out_dir, "deprecation_warning.boot.shitlist.json")
      env, *argv = DeprecationTracker::BootCapture.boot_command(
        output_path: output_path,
        app_root: app_root
      )
      # The generated app has no Gemfile, so use the one running this spec.
      env = env.merge("BUNDLE_GEMFILE" => Bundler.default_gemfile.to_s)

      _stdout, stderr, status = Open3.capture3(env, *argv, chdir: app_root)
      captured = File.exist?(output_path) ? JSON.parse(File.read(output_path)) : nil

      yield(captured, status.exitstatus, stderr)
    end
  end

  around do |example|
    Dir.mktmpdir("boot-capture-app") do |dir|
      @app_root = dir
      write_app(dir)
      example.run
    end
  end

  attr_reader :app_root

  it "captures the deprecations emitted while the app loads, initializes and eager-loads" do
    capture_boot(app_root) do |captured, exit_status, stderr|
      expect(exit_status).to eq(0), "boot failed:\n#{stderr}"
      messages = captured.fetch("boot")

      expect(messages).to include(a_string_matching(/emitted while loading the app/))
      expect(messages).to include(a_string_matching(/emitted from an initializer/))
      expect(messages).to include(a_string_matching(/emitted while applying config/))
      expect(messages).to include(a_string_matching(/emitted from the environment config/))
      expect(messages).to include(a_string_matching(/emitted from a class body/))
    end
  end

  it "ignores Kernel#warn output that is not a deprecation" do
    capture_boot(app_root) do |captured, _exit_status, _stderr|
      expect(captured.fetch("boot")).not_to include(a_string_matching(/unrelated warning/))
    end
  end

  it "buckets everything it captures under \"boot\"" do
    capture_boot(app_root) do |captured, _exit_status, _stderr|
      expect(captured.keys).to eq(["boot"])
    end
  end

  it "records each deprecation once, even though the app sets its own behavior" do
    capture_boot(app_root) do |captured, _exit_status, _stderr|
      initializer_messages = captured.fetch("boot").grep(/emitted from an initializer/)

      expect(initializer_messages.size).to eq(1)
    end
  end

  it "stores project-relative paths, so the shitlist is committable" do
    capture_boot(app_root) do |captured, _exit_status, _stderr|
      class_body_message = captured.fetch("boot").grep(/emitted from a class body/).first

      expect(class_body_message).to include("app/models/legacy_thing.rb")
      expect(class_body_message).not_to include(app_root)
    end
  end

  it "exits with a distinct status when the directory is not a Rails app" do
    Dir.mktmpdir("not-an-app") do |not_an_app|
      capture_boot(not_an_app) do |captured, exit_status, stderr|
        expect(exit_status).to eq(DeprecationTracker::BootCapture::NO_APP_EXIT)
        expect(stderr).to include("no config/application.rb")
        expect(captured).to be_nil
      end
    end
  end
end
