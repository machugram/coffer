cask "coffer" do
  version "0.1.1"
  # scripts/package-release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "7c0f3b10d5f567b7ba2232a3cacab91effdfc2a8fb78fbd3fe1f08b1cd39bcf6"
  url "https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
end
