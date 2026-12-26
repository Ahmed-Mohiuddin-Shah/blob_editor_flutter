# blob_editor

Sticker and meme editor for images, GIFs and videos, plus a print sheet layout editor.

Designs are saved as JSON (**BLOB Composition v2**, a 1024 × 1024 canvas) that the npm package [`blob-editor`](https://www.npmjs.com/package/blob-editor) also reads and writes, so a sticker made in your app can be edited on your website.

| Cut out | Text and background | Trim |
|:---:|:---:|:---:|
| ![Tapping around a character to cut it out, then adding a white sticker border](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/068bdbd4366e835a88d2b40dab63c862a379b7de/doc/cutout.gif) | ![Adding text, changing its size and colour, then picking a background colour](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/068bdbd4366e835a88d2b40dab63c862a379b7de/doc/text.gif) | ![Playing a GIF, then choosing where it starts and ends](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/068bdbd4366e835a88d2b40dab63c862a379b7de/doc/trim.gif) |

| Video | Print sheet: arrange | Print sheet: grid |
|:---:|:---:|:---:|
| ![Playing a video, moving to another moment, then playing on from there](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/fded95cdce6d046cbd0499e378a5e0ffc1808e47/doc/video.gif) | ![Placing stickers on an A4 page, then moving, resizing and turning them](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/fded95cdce6d046cbd0499e378a5e0ffc1808e47/doc/print-arrange.gif) | ![Filling an A4 page with a grid of stickers, then adding a row](https://raw.githubusercontent.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter/fded95cdce6d046cbd0499e378a5e0ffc1808e47/doc/print-grid.gif) |

Recorded on an Android phone. The first three are from BLOB, a sticker app built with this package.

| Platform | Support |
|----------|---------|
| Android | API 21 and later |
| iOS | **Beta.** iOS 15 and later. Tested on a simulator only, not yet on an iPhone. |
| Web, desktop | Not supported. Video needs the Android or iOS plugin. |

Requires Flutter 3.47 or later.

## Install

```bash
flutter pub add blob_editor
```

On iOS, say why you need photos in `ios/Runner/Info.plist`:

```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>Choose photos and videos to turn into stickers.</string>
```

Android needs no permissions for the editor itself.

## Usage

Give the editor the full screen, or any space with a fixed height.

```dart
import 'package:blob_editor/blob_editor.dart';

BlobEditor(
  // Leave out sourceFile to show a picker for an image, GIF or video.
  sourceFile: file,
  title: const Text('New sticker'),
  onCancel: () => Navigator.of(context).maybePop(),
  onExport: (payload) async {
    // Upload every file, then point the design at your own ids.
    final ids = <String, String>{};
    for (final asset in payload.assets) {
      ids[asset.id] = await upload(asset.file);
    }
    await save(remapAssetIds(payload.document, ids).toJson(), payload.full);
  },
)
```

The exported pictures are stills. To get an animated GIF or MP4, send the design to a server and run `blob-editor/encode` from the npm package there. Muted video, or a video with no audio track, encodes as GIF. Unmuted video with sound encodes as MP4.

To reopen a saved design, pass `document` and a `resolveAsset` that returns the file behind each id:

```dart
BlobEditor(
  document: saved,
  resolveAsset: (id) async => XFile.fromData(await download(id)),
  onExport: onExport,
)
```

Files that `resolveAsset` returned come back in `payload.assets` under the same ids, so you can skip uploading them again.

### Parameters

| Parameter | Meaning |
|------|---------|
| `sourceFile` | Main image, GIF or video, as an `XFile`. |
| `sourceAsset` | The same as an `ImageProvider`. A network image only gives a still picture; use `sourceFile` for GIFs and videos. |
| `document` | Saved design. Older versions are upgraded. |
| `resolveAsset` | Returns the file behind an id. Needed to reopen cutouts and added images. |
| `prepareAsset` | Runs on files picked in the editor, for example to compress them to your upload limit. |
| `onExport` | Receives `document`, `assets`, and PNG stills `chat` (128), `thumbnail` (256) and `full` (1024). May return a future; the button stays busy until it completes. |
| `onCancel` | Shows a back button. |
| `onDirtyChange` | Called when there are, or are no longer, unsaved edits. |
| `title`, `exportLabel`, `cancelLabel` | Text in the top bar. |
| `primary`, `onPrimary`, `secondary`, `onSecondary` | Accent colours. |
| `themeMode` | `BlobThemeMode.light`, `.dark` or `.system` (default). |
| `blocky` | `true` for square corners. |
| `maxDurationMs` | GIF and video limit. Default 10 000. |

Each entry in `assets` has `id`, `file`, `kind`, `width`, `height` and `role`, which is `primary`, `overlay` or `mask`.

### Showing a failed save

Throw a `BlobEditorException` from `onExport` to show its message in the editor. Any other error shows a general message. The edits stay in both cases.

### Warning about unsaved edits

Keep the value from `onDirtyChange` and use it with `PopScope`:

```dart
PopScope(
  canPop: !dirty,
  onPopInvokedWithResult: (didPop, _) {
    if (!didPop) askToLeave();
  },
  child: BlobEditor(onDirtyChange: (d) => setState(() => dirty = d), /* … */),
)
```

[`example/lib/main.dart`](example/lib/main.dart) has a complete version.

### Good to know

- Videos preview without sound. The sound setting applies to the encoded file.
- A video with no audio track stays muted. The Sound tool is hidden.
- On iOS, a playing video shows frames from up to half a second away, so it can look choppy. This is most visible in videos with few key frames. Android plays every frame it has time for. Scrubbing, trimming and exports are exact on both.
- On Android, pressing Play far from the previous key frame can take a few seconds to start, because the frames between have to be decoded first.
- A mask covers the whole source image, up to 2048 px on its longest side, and stores the cutout in its alpha channel. The white border is not part of it.
- Wide spaces show tools, canvas and size previews side by side. Narrow ones keep the canvas in view, with the tools below it.

## Print sheets

```dart
PrintLayout(
  assets: const [PrintAssetMeta(id: 's1', label: 'Cat')],
  resolveAsset: (id) => decodeSticker(id), // a ui.Image, which you dispose
  onExport: (payload) {
    // payload.document.toJson() is the sheet, in millimetres.
    // payload.previewPng is a picture of it.
  },
)
```

For a PDF, run `encodePrint` from `blob-editor/encode` on a server. You can add to `assets` at any time; the layout is kept. `document`, `title`, `trayActions`, `onDirtyChange` and the colour parameters work as they do above.

## Without the widgets

`createFromSource`, `validateDocument`, `collectAssetIds`, `remapAssetIds`, `renderExports` and `renderFrameImage` work on designs directly. For sheets there are `pageA4`, `layoutGrid`, `validatePrintDocument` and `renderPrintPng`.

## License

MIT. The bundled Anton font is under the [SIL Open Font License](assets/fonts/Anton-OFL.txt).
