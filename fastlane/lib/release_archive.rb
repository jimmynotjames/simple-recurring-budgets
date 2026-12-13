require "fileutils"

# Archives and exports the App Store .ipa with plain xcodebuild, ported from checklists'
# ReleaseBuild#archive_and_export. fastlane's build_app (gym) opens the project with the
# xcodeproj gem, which can't read the Xcode 27.2 project.xcproj format. This is the permanent
# approach: the release lanes don't depend on that gem, even once it can read the format.
class ReleaseArchive
  PROJECT = "simple-recurring-budgets.xcodeproj".freeze
  SCHEME = "simple-recurring-budgets".freeze

  # manageAppVersionAndBuildNumber is off because the lanes set CURRENT_PROJECT_VERSION
  # themselves before archiving.
  EXPORT_OPTIONS = <<~PLIST.freeze
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>destination</key><string>export</string>
      <key>manageAppVersionAndBuildNumber</key><false/>
      <key>method</key><string>app-store-connect</string>
      <key>signingStyle</key><string>automatic</string>
      <key>teamID</key><string>EDMB3Z5KAY</string>
    </dict>
    </plist>
  PLIST

  def initialize(root)
    @root = root
  end

  def archive_and_export(output)
    archive_path = File.join(output, "#{SCHEME}.xcarchive")
    logs = File.join(output, "logs")
    FileUtils.mkdir_p(logs)
    # Not output/ExportOptions.plist, which the export writes over with its own copy.
    plist = File.join(logs, "export-options-input.plist")
    File.write(plist, EXPORT_OPTIONS)
    ipa = File.join(output, "#{SCHEME}.ipa")
    # The output folder is reused; a previous run's .ipa must not pass for this one.
    FileUtils.rm_f(ipa)
    xcodebuild!("archive", File.join(logs, "archive.log"),
                "clean", "archive", "-project", File.join(@root, PROJECT), "-scheme", SCHEME,
                "-configuration", "Release", "-destination", "generic/platform=iOS",
                "-archivePath", archive_path, "-derivedDataPath", File.join(@root, "tmp/release-derived-data"),
                "-allowProvisioningUpdates", "CODE_SIGN_STYLE=Automatic")
    xcodebuild!("export", File.join(logs, "export.log"),
                "-exportArchive", "-archivePath", archive_path, "-exportPath", output,
                "-exportOptionsPlist", plist, "-allowProvisioningUpdates")
    raise "Export succeeded but wrote no #{ipa}" unless File.file?(ipa)
    ipa
  end

  def xcodebuild!(stage, log, *args)
    puts "xcodebuild #{stage}: logging to #{log}"
    return if system("xcodebuild", *args, out: log, err: [:child, :out])

    # Binary read: a non-UTF-8 locale must not turn a build failure into an encoding error.
    errors = File.binread(log).lines.grep(/error:/).first(20).join
    raise "xcodebuild #{stage} failed; see #{log}\n#{errors}"
  end
end
