# frozen_string_literal: true

class DeprecationTracker
  # Captures the deprecation warnings an app emits while it boots and eager-loads,
  # which the per-test tracker never sees.
  class BootCapture
    RUNNER_PATH = File.expand_path("boot_capture_runner.rb", __dir__)
    OUTPUT_ENV = "DEPRECATION_BOOT_OUTPUT"
    APP_ROOT_ENV = "DEPRECATION_BOOT_APP_ROOT"
    NO_APP_EXIT = 4

    def self.default_output_path(next_mode: false)
      name = next_mode ? "deprecation_warning.boot.next.shitlist.json" : "deprecation_warning.boot.shitlist.json"
      File.join("spec", "support", name)
    end

    # Returned as `[env, *argv]` for `system(*command)`, so nothing goes through a shell.
    def self.boot_command(output_path: nil, next_mode: false, app_root: nil)
      raise ArgumentError, "output_path is required" unless output_path
      env = {
        "RAILS_ENV" => "test",
        OUTPUT_ENV => output_path.to_s,
        APP_ROOT_ENV => (app_root || Dir.pwd).to_s
      }
      if next_mode
        env["BUNDLE_GEMFILE"] = "Gemfile.next"
        env["BUNDLE_CACHE_PATH"] = "vendor/cache.next"
      end
      [env, "bundle", "exec", "ruby", RUNNER_PATH]
    end

    def self.command_display(command)
      env, argv = command[0], command[1..-1]
      env_str = env.reject { |_key, value| value.nil? }.map { |key, value| "#{key}=#{value}" }.join(" ")
      parts = env_str.empty? ? argv : [env_str] + argv
      parts.join(" ")
    end

    def self.partial_path_for(output_path)
      "#{output_path}.partial"
    end

    def self.boot_result(succeeded, exit_status, output_written)
      return :no_app if exit_status == NO_APP_EXIT
      return :failed unless succeeded && output_written
      :ok
    end
  end
end
