cask "coffer" do
  version "0.1.0"
  # scripts/package-release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "REPLACE_WITH_SHA256"
  url "https://pub-37e16769815f488ba73be54a7d7aed98.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
end
