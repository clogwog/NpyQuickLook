# NpyQuickLook

A native macOS Quick Look previewer for NumPy `.npy` and `.npz` files.
Select a file in Finder, press **Space**, and see what is inside: no Python, no Jupyter, no numpy needed.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" width="600" alt="Preview of docs/demo.npz: a summary table of four arrays, then the uint8 image array with its stats, the array drawn as a picture, and its values">
  </picture>
</p>

<p align="center"><sub>Preview of <a href="docs/demo.npz"><code>docs/demo.npz</code></a> (made by <code>scripts/make_demo.py</code>). It follows the system light/dark setting.</sub></p>

For every array in the file it shows:

- **dtype, shape, size**, memory order and file format version
- **min / max / mean / std** and a NaN count
- **the values**: a list for 1-D, a grid for 2-D, and 2-D slices for higher dimensions.
  Long axes show the first and last entries with `…` in between.
- **pictures** when the array looks like image data (height and width 16–4096 px):
  - a single image: `HxW` grayscale, or `HxWx1`, `HxWx3`, `HxWx4`
  - a stack of frames: `NxHxW` or `NxHxWx1/3/4`, drawn as a row of thumbnails labelled `[0]`, `[1]`, …
    (up to 16 frames), e.g. a `(8, 64, 192)` clip of eye crops

  A 3-D array whose last axis is 1, 3 or 4 counts as one image with channels, so `(480, 640, 3)` is one
  RGB picture. Channels-first data such as `(3, 224, 224)` shows as 3 gray frames.
  `uint8` is drawn as-is, floats in `[0, 1]` are scaled, anything else is stretched from min to max
  (one range for the whole array, so frames of a stack are comparable). Three channels are drawn as
  RGB, so OpenCV (BGR) images show red and blue swapped.

`.npz` files get a summary table of all arrays with links to each one.

Requires macOS 12 (Monterey) or later. Universal (Apple silicon and Intel).

## Install

### Option 1: build from source (recommended)

Needs the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/clogwog/NpyQuickLook.git
cd NpyQuickLook
scripts/build.sh install
```

This builds the app, copies it to `~/Applications/NpyQuickLook.app`, registers the `.npy` and
`.npz` file types, and opens the app once (it shows a small "installed" dialog you can close).
macOS only turns on a Quick Look extension after its app has been opened at least once.

### Option 2: download the prebuilt app

1. Download `NpyQuickLook.zip` from the [latest release](https://github.com/clogwog/NpyQuickLook/releases/latest) and unzip it.
2. Move `NpyQuickLook.app` to `~/Applications` (or `/Applications`).
3. The app is not signed with an Apple Developer ID or notarized, so macOS blocks it the first
   time. Remove the download quarantine flag:
   ```sh
   xattr -dr com.apple.quarantine ~/Applications/NpyQuickLook.app
   ```
4. Open `NpyQuickLook.app` once and close the dialog.

### Check it worked

Select a `.npy` or `.npz` file in Finder and press Space. If you still get the generic file icon:

```sh
pluginkit -m -v -i io.github.clogwog.npyquicklook.preview   # a leading "+" means enabled
qlmanage -r                                                 # reload Quick Look
```

You can also switch the extension on or off in **System Settings → General → Login Items &
Extensions → Quick Look**.

Quick Look only handles Space. Double-clicking still opens the file in whatever app you have
set as its default.

### Uninstall

```sh
pluginkit -r ~/Applications/NpyQuickLook.app/Contents/PlugIns/NpyPreview.appex
rm -rf ~/Applications/NpyQuickLook.app
qlmanage -r
```

## What it supports

- **dtypes:** `bool`, `int8`–`int64`, `uint8`–`uint64`, `float16`/`32`/`64`, `complex64`/`128`,
  fixed-width byte strings (`S`) and unicode strings (`U`), little or big endian
- C and Fortran order, `.npy` format versions 1, 2 and 3, 0-d scalars, empty arrays
- `.npz` written by `np.savez` (stored) and `np.savez_compressed` (deflated), including ZIP64
- **Not shown:** object, structured and datetime arrays show their header but not their values.
  Object arrays are pickles, and the previewer never runs pickle code.

**Large files:** `.npy` files are memory-mapped, not loaded. Stats cover the first 16 million
elements. Compressed `.npz` members bigger than 128 MB uncompressed are previewed from their
first 128 MB. A 4K RGB image, 50 million floats or a 30 million element compressed array each
render in under 1.5 seconds.

## Command line

The same page can be rendered to an HTML file, which is handy for debugging or for sharing:

```sh
swift run npyview file.npz out.html
open out.html
```

## How it works

| Path | What |
| --- | --- |
| `Sources/NpyCore` | `.npy` header and value parser, zip/deflate reader, HTML and PNG rendering |
| `Sources/npyview` | command line tool that writes the preview page to an HTML file |
| `Extension/` | Quick Look preview extension (sandboxed, data-based HTML preview) |
| `App/` | minimal host app that declares the `org.numpy.npy` / `org.numpy.npz` file types |
| `scripts/build.sh` | builds the app with `swiftc` (no Xcode project); `install` and `zip` modes |
| `Tests/NpyCoreTests` | unit tests over fixture files written by real numpy |
| `scripts/make_fixtures.py` | regenerates the fixtures (needs numpy) |
| `scripts/make_demo.py` | regenerates `docs/demo.npz`, the file in the screenshot (needs numpy) |

Everything is plain Swift and Apple frameworks; there are no third-party dependencies.

## Development

```sh
swift test                   # unit tests
scripts/build.sh             # build build/NpyQuickLook.app
scripts/build.sh install     # build and install into ~/Applications
scripts/build.sh zip         # build and write build/NpyQuickLook.zip for a release
```

## License

MIT, see [LICENSE](LICENSE).
