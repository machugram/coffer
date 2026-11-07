cask "coffer" do
  version "0.1.0"
  # scripts/package-release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "REPLACE_WITH_SHA256"
  url "https://github.com/machugram/coffer/releases/download/v#{version}/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
end
