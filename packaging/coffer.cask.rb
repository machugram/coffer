cask "coffer" do
  version "0.1.2"
  # scripts/package-release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "fec49e89a7879be000dd559606c97317c4c22ab9fa8e0960ba218e3d6515942d"
  url "https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"

  app "Coffer.app"
  binary "#{appdir}/Coffer.app/Contents/Resources/coffer"
  manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"
end
