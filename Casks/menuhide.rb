# Homebrew cask, updated by the release workflow.
#   brew tap lucal2211/menuhide https://github.com/lucal2211/MenuHide
#   brew install --cask menuhide
cask "menuhide" do
  version "0.6"
  sha256 "b7da973843134ebcb8daaf8036a4cb156e33cbe2cdeb6f043c882584691a375d"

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
