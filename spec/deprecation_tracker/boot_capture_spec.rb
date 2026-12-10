# frozen_string_literal: true

require "spec_helper"

require_relative "../../lib/deprecation_tracker/boot_capture"

RSpec.describe DeprecationTracker::BootCapture do
  describe ".boot_command" do
    it "returns an env hash + argv for system (no shell), running the gem runner" do
      env, *argv = described_class.boot_command(output_path: "spec/support/deprecation_warning.boot.shitlist.json")

      expect(argv).to eq(["bundle", "exec", "ruby", described_class::RUNNER_PATH])
      expect(env["RAILS_ENV"]).to eq("test")
      expect(env["DEPRECATION_BOOT_OUTPUT"]).to eq("spec/support/deprecation_warning.boot.shitlist.json")
      expect(env["DEPRECATION_BOOT_APP_ROOT"]).to eq(Dir.pwd)
    end

    it "selects the next bundle with BUNDLE_GEMFILE + BUNDLE_CACHE_PATH" do
      env, * = described_class.boot_command(output_path: "out.json", next_mode: true)

      expect(env["BUNDLE_GEMFILE"]).to eq("Gemfile.next")
      expect(env["BUNDLE_CACHE_PATH"]).to eq("vendor/cache.next")
    end

    it "takes the app root from the caller so the runner can find config/application" do
      env, * = described_class.boot_command(output_path: "out.json", app_root: "/somewhere/app")

      expect(env["DEPRECATION_BOOT_APP_ROOT"]).to eq("/somewhere/app")
    end

    it "leaves BUNDLE_GEMFILE and BUNDLE_CACHE_PATH at Bundler defaults for the current bundle" do
      env, * = described_class.boot_command(output_path: "out.json")

      expect(env).not_to have_key("BUNDLE_GEMFILE")
      expect(env).not_to have_key("BUNDLE_CACHE_PATH")
    end

    it "requires output_path" do
      expect { described_class.boot_command }.to raise_error(ArgumentError, /output_path is required/)
    end

    it "passes the output path as an env value, never spliced into a shell string" do
      awkward = "a path with spaces.json"
      env, *argv = described_class.boot_command(output_path: awkward)

      expect(env["DEPRECATION_BOOT_OUTPUT"]).to eq(awkward)
      expect(argv).to eq(["bundle", "exec", "ruby", described_class::RUNNER_PATH])
    end
  end

  describe ".command_display" do
    it "renders a readable line" do
      display = described_class.command_display(described_class.boot_command(output_path: "out.json"))

      expect(display).to include("RAILS_ENV=test")
      expect(display).to include("DEPRECATION_BOOT_OUTPUT=out.json")
      expect(display).to include("bundle exec ruby #{described_class::RUNNER_PATH}")
    end

    it "omits unset (nil) env vars rather than rendering them as blank assignments" do
      display = described_class.command_display([{ "KEEP" => "1", "DROP" => nil }, "bundle"])

      expect(display).to include("KEEP=1")
      expect(display).not_to include("DROP")
    end
  end

  describe ".default_output_path" do
    it "follows the tracker's spec/support convention with a .boot marker" do
      expect(described_class.default_output_path).to eq("spec/support/deprecation_warning.boot.shitlist.json")
    end

    it "distinguishes the next bundle" do
      expect(described_class.default_output_path(next_mode: true)).to eq("spec/support/deprecation_warning.boot.next.shitlist.json")
    end
  end

  describe ".partial_path_for" do
    it "is the output path plus .partial (a sibling, for a same-dir atomic rename)" do
      expect(described_class.partial_path_for("spec/support/x.json")).to eq("spec/support/x.json.partial")
    end
  end

  describe ".boot_result" do
    it "flags a missing app by its exit status, whatever else happened" do
      expect(described_class.boot_result(false, described_class::NO_APP_EXIT, false)).to eq(:no_app)
    end

    it "is :failed when the process failed or wrote no partial" do
      expect(described_class.boot_result(false, 1, true)).to eq(:failed)   # non-zero exit
      expect(described_class.boot_result(true, 0, false)).to eq(:failed)   # no output written
      expect(described_class.boot_result(nil, nil, false)).to eq(:failed)  # Ctrl-C: system -> nil
    end

    it "is :ok only when the process succeeded and the partial was written" do
      expect(described_class.boot_result(true, 0, true)).to eq(:ok)
    end
  end
end
