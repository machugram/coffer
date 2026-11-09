# Coffer

Named, gapless workspaces for macOS. The layout is a JSON file in `~/.config/coffer/`.

[![Layout editor for the tria workspace](site/media/canvas.png)](https://coffer.magio.ie)

[coffer.magio.ie](https://coffer.magio.ie)

## Quick install

macOS 14 or later. You need Xcode and [xcodegen](https://github.com/yonaskolb/XcodeGen).

```bash
curl -fsSL https://coffer.magio.ie/install.sh | bash
```

That clones the source, builds the window manager, and opens it. On first launch, allow Coffer under **System Settings → Privacy & Security → Accessibility**.

## Build from source

```bash
xcodegen generate
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Coffer.app
```

`Coffer` is the window manager. The licensed agent desk is the `CofferAgent` scheme:

```bash
xcodebuild -scheme CofferAgent -configuration Agent -destination 'platform=macOS' -derivedDataPath build/DerivedData build
```
