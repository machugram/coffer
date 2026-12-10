cask "coffer" do
  version "0.1.5"
  # scripts/release.sh writes dist/coffer.rb with the sha256 of the disk image it just built.
  sha256 "de205f5158c91ae2a74efcfd90b0037d591278df90001cf290c06aef7af50b4f"
  url "https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: :sonoma

  app "Coffer.app"
  binary "#{appdir}/Coffer.app/Contents/Resources/coffer"
  manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"
end
