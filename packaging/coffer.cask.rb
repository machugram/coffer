cask "coffer" do
  version "0.1.3"
  # scripts/package-release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "a8a2f824f325172f6a6e9cc2f9c83478bea0fcc66bd659411a51b67e8efaf5f9"
  url "https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
  binary "#{appdir}/Coffer.app/Contents/Resources/coffer"
  manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"
end
