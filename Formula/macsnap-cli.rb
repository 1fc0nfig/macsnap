class MacsnapCli < Formula
  desc "Command-line screenshot utility for macOS"
  homepage "https://github.com/1fc0nfig/macsnap"
  url "https://github.com/1fc0nfig/macsnap/releases/download/v1.4.0/macsnap-cli-v1.4.0.zip"
  sha256 "6f5f37a7c2bff28d3aa024c277ab57daa43c37641aa62d9c3b0dbeed6ae45cd3"
  version "1.4.0"
  license "MIT"

  depends_on :macos => :monterey

  def install
    bin.install "macsnap-cli"
  end

  test do
    system "#{bin}/macsnap-cli", "--help"
  end
end
