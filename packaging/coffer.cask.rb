cask "coffer" do
  version "0.1.4"
  # scripts/release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "0b078fd874b13822b9144a800a62d9884f4bf3341715e1322b0691826c8318de"
  url "https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
  binary "#{appdir}/Coffer.app/Contents/Resources/coffer"
  manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"
end
