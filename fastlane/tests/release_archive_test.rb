require "minitest/autorun"
require "tmpdir"
require_relative "../lib/release_archive"

class ReleaseArchiveTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  class XcodebuildRecorder < ReleaseArchive
    attr_reader :runs
    attr_accessor :fail_stage, :write_ipa

    def initialize(root)
      super
      @runs = []
      @write_ipa = true
    end

    def xcodebuild!(stage, log, *args)
      @runs << [stage, log, args]
      raise "xcodebuild #{stage} failed" if stage == @fail_stage
      return unless stage == "export" && @write_ipa

      File.write(File.join(args[args.index("-exportPath") + 1], "#{SCHEME}.ipa"), "")
    end
  end

  def setup
    FileUtils.mkdir_p(File.join(ROOT, "tmp"))
    @root = Dir.mktmpdir("release-archive-test-", File.join(ROOT, "tmp"))
    @output = File.join(@root, "out")
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_archives_release_with_automatic_signing_then_exports_for_app_store_connect
    release = XcodebuildRecorder.new(@root)
    assert_equal File.join(@output, "simple-recurring-budgets.ipa"), release.archive_and_export(@output)
    assert_equal %w[archive export], release.runs.map(&:first)
    archive = release.runs[0][2]
    assert_equal %w[clean archive], archive.first(2)
    assert_equal File.join(@root, ReleaseArchive::PROJECT), archive[archive.index("-project") + 1]
    assert_equal "simple-recurring-budgets", archive[archive.index("-scheme") + 1]
    assert_equal "Release", archive[archive.index("-configuration") + 1]
    assert_includes archive, "-allowProvisioningUpdates"
    assert_includes archive, "CODE_SIGN_STYLE=Automatic"
    export = release.runs[1][2]
    assert_includes export, "-allowProvisioningUpdates"
    assert_equal archive[archive.index("-archivePath") + 1], export[export.index("-archivePath") + 1]
    plist = File.read(export[export.index("-exportOptionsPlist") + 1])
    assert_includes plist, "<key>method</key><string>app-store-connect</string>"
    assert_includes plist, "<key>manageAppVersionAndBuildNumber</key><false/>"
    assert_includes plist, "<key>teamID</key><string>EDMB3Z5KAY</string>"
  end

  def test_archive_failure_skips_export
    release = XcodebuildRecorder.new(@root)
    release.fail_stage = "archive"
    assert_raises(RuntimeError) { release.archive_and_export(@output) }
    assert_equal %w[archive], release.runs.map(&:first)
  end

  def test_export_without_ipa_fails
    release = XcodebuildRecorder.new(@root)
    release.write_ipa = false
    error = assert_raises(RuntimeError) { release.archive_and_export(@output) }
    assert_match(/wrote no/, error.message)
  end

  def test_previous_ipa_does_not_pass_for_a_failed_export
    release = XcodebuildRecorder.new(@root)
    release.write_ipa = false
    FileUtils.mkdir_p(@output)
    File.write(File.join(@output, "simple-recurring-budgets.ipa"), "stale")
    assert_raises(RuntimeError) { release.archive_and_export(@output) }
  end

  def test_xcodebuild_failure_names_the_log_and_its_errors
    bin = File.join(@root, "bin")
    FileUtils.mkdir_p(bin)
    fake = File.join(bin, "xcodebuild")
    File.write(fake, "#!/bin/sh\necho 'note: building'\necho 'x.swift:1: error: boom'\nprintf '\\377\\n'\nexit 65\n")
    File.chmod(0o755, fake)
    log = File.join(@root, "archive.log")
    previous = ENV["PATH"]
    ENV["PATH"] = "#{bin}:#{previous}"
    error = assert_raises(RuntimeError) { ReleaseArchive.new(@root).xcodebuild!("archive", log, "archive") }
    assert_includes error.message, log
    assert_includes error.message, "error: boom"
    refute_includes error.message, "note: building"
  ensure
    ENV["PATH"] = previous
  end
end
