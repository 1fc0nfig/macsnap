cask "macsnap" do
  version "1.4.0"
  sha256 "40e6d9d16b8f1b05e4040ede9d54e8cb909d71b73457d0d37a26cd9a017e3289"

  url "https://github.com/1fc0nfig/macsnap/releases/download/v#{version}/MacSnap-#{version}.dmg"
  name "MacSnap"
  desc "Lightweight screenshot utility that saves to clipboard and filesystem"
  homepage "https://github.com/1fc0nfig/macsnap"

  depends_on macos: ">= :monterey"

  app "MacSnap.app"
  binary "#{appdir}/MacSnap.app/Contents/MacOS/macsnap-cli", target: "macsnap-cli"

  zap trash: [
    "~/.config/macsnap",
  ]
end
