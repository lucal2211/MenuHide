# Homebrew cask, updated by the release workflow.
#   brew tap lucal2211/menuhide https://github.com/lucal2211/MenuHide
#   brew install --cask menuhide
cask "menuhide" do
  version "0.5"
  sha256 "f93a6a5f96a3f0a7a46eb42f3252273c3a7c21243c24d96eba3f5e220aeb69f4"

  url "https://github.com/lucal2211/MenuHide/releases/download/v#{version}/MenuHide-#{version}.dmg"
  name "MenuHide"
  desc "Hides menu bar icons"
  homepage "https://github.com/lucal2211/MenuHide"

  depends_on macos: ">= :sonoma"

  app "MenuHide.app"

  # The app isn't notarized (no paid developer account), so macOS would block the first launch.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/MenuHide.app"]
  end

  uninstall quit: "de.luca.menuhide"

  zap trash: "~/Library/Preferences/de.luca.menuhide.plist"
end
