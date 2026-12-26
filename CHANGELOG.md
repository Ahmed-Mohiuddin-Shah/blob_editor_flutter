## 0.3.0

Changed

- A video with no audio track opens muted (`mute_source: true`). The Sound tool is hidden, so it cannot be unmuted.
- Server encode of a muted or silent video is GIF in chat, thumbnail and full (see `blob-editor` 0.6). Unmuted video with sound stays MP4.

## 0.2.2

Fixed

- Android: videos with few key frames play in the editor. The picture used to stay on the nearest key frame, often the first frame. iOS still shows nearby frames while playing; see the README.

Added

- Demo recordings of video playback and print sheets.

## 0.2.1

- Demo recordings in the README and on pub.dev. No code changes.

## 0.2.0

Fixed

- Added images are no longer lost: `onExport` now gives you every file the design uses, in `assets`.
- Reopening a design restores its cutouts and added images, through the new `resolveAsset`.
- The exported mask was fully opaque, so other renderers cut nothing out. It now holds the cutout.
- Cutouts stay in place when the image is cropped, and the brush and shape tools work on rotated images.
- Fast brush strokes no longer lose dabs. Undo covers brush strokes and crops.
- Tapping another object selects it, and objects can be removed.
- Videos report their real, rotated size, so crops match after encoding.
- Text uses a bundled Anton font. It used to be downloaded, so offline exports could use another font.
- Files that can't be opened, and saves that fail, show a message.
- Pictures are freed when the editor closes.
- The white border looks equally wide on small pictures and camera photos.
- Sliders and the Play button have proper names in screen readers.

Added

- iOS support, in beta. It has only been tested on a simulator.
- `BlobEditor`: `sourceFile`, `resolveAsset`, `prepareAsset`, `maxDurationMs`, `title`, `exportLabel`, `cancelLabel`, `onDirtyChange`.
- `PrintLayout`: undo, `title`, `exportLabel`, `cancelLabel`, `trayActions`, `onDirtyChange`.
- `onExport` may return a future. The button stays busy, and the message of a `BlobEditorException` is shown in the editor.
- `collectAssetIds` and `remapAssetIds`.

Changed

- New look, matching `blob-editor` 0.5 on the web: flat surfaces, icons, and one layout for phones and tablets. The frosted glass style is gone. `blocky` and the colour parameters still work.
- `ExportPayload.mask` is now the plain cutout, the same size as the source image and without the border. Masks saved by older versions still open correctly. Prefer `assets`, which has one mask per image.
- New videos keep their sound by default.
- `google_fonts` is no longer a dependency.

## 0.1.0

- Initial BLOB Composition core (validate, ops, remix, sizes, render)
- Drop-in `BlobEditor` with gallery pick, cutout tools, and export chat/thumbnail/full (+ optional mask)
- Sibling `PrintLayout` for printable sticker sheets (PrintDocument v1)
