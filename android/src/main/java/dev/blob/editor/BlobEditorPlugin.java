package dev.blob.editor;

import android.graphics.Bitmap;
import android.media.MediaMetadataRetriever;
import android.os.Handler;
import android.os.Looper;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Reads video size, length and single frames. Everything touching the retriever runs on one worker. */
public class BlobEditorPlugin implements FlutterPlugin, MethodCallHandler {
  private MethodChannel channel;
  private final ExecutorService executor = Executors.newSingleThreadExecutor();
  private final Handler main = new Handler(Looper.getMainLooper());
  private MediaMetadataRetriever retriever;
  private String openPath;

  @Override
  public void onAttachedToEngine(FlutterPlugin.FlutterPluginBinding binding) {
    channel = new MethodChannel(binding.getBinaryMessenger(), "blob_editor/video_poster");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onMethodCall(MethodCall call, Result result) {
    switch (call.method) {
      case "release":
        // On the worker, so a frame being read is never pulled from under it.
        executor.execute(
            () -> {
              releaseRetriever();
              main.post(() -> result.success(null));
            });
        return;
      case "durationMs":
        run(call, result, this::info);
        return;
      case "posterPng":
        run(call, result, () -> frame(call));
        return;
      default:
        result.notImplemented();
    }
  }

  private void run(MethodCall call, Result result, Callable<Object> work) {
    final String path = call.argument("path");
    if (path == null || path.isEmpty()) {
      result.error("bad_args", "path required", null);
      return;
    }
    executor.execute(
        () -> {
          try {
            openRetriever(path);
            final Object answer = work.call();
            main.post(() -> result.success(answer));
          } catch (Exception | OutOfMemoryError e) {
            releaseRetriever();
            main.post(() -> result.error("video_failed", e.getMessage(), null));
          }
        });
  }

  /** Size as shown, after the rotation stored in the file. */
  private Object info() {
    final int width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH);
    final int height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT);
    final boolean sideways =
        number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0;
    final Map<String, Object> map = new HashMap<>();
    map.put("durationMs", number(MediaMetadataRetriever.METADATA_KEY_DURATION));
    map.put("width", sideways ? height : width);
    map.put("height", sideways ? width : height);
    return map;
  }

  private int number(int key) {
    final String v = retriever.extractMetadata(key);
    return v == null ? 0 : Integer.parseInt(v);
  }

  private Object frame(MethodCall call) throws IOException {
    final Number maxWidthArg = call.argument("maxWidth");
    final int maxWidth = maxWidthArg == null ? 480 : maxWidthArg.intValue();
    final Number timeMs = call.argument("timeMs");
    final long timeUs = timeMs == null ? 0 : Math.max(0, (long) (timeMs.doubleValue() * 1000));
    final boolean accurate = !Boolean.FALSE.equals(call.argument("accurate"));

    // Exact frames to scrub and export; key frames, which are faster, while playing.
    Bitmap frame =
        retriever.getFrameAtTime(
            timeUs,
            accurate
                ? MediaMetadataRetriever.OPTION_CLOSEST
                : MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
    if (frame == null) {
      frame = retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
    }
    if (frame == null) {
      frame = retriever.getFrameAtTime();
    }
    if (frame == null) {
      throw new IOException("could not decode video frame");
    }
    final Bitmap scaled = scaleDown(frame, maxWidth);
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    scaled.compress(Bitmap.CompressFormat.JPEG, accurate ? 85 : 60, out);
    if (scaled != frame) {
      scaled.recycle();
    }
    frame.recycle();
    return out.toByteArray();
  }

  private void openRetriever(String path) {
    if (retriever != null && path.equals(openPath)) {
      return;
    }
    releaseRetriever();
    retriever = new MediaMetadataRetriever();
    retriever.setDataSource(path);
    openPath = path;
  }

  private void releaseRetriever() {
    if (retriever == null) {
      return;
    }
    try {
      retriever.release();
    } catch (Exception ignored) {
      // Nothing left to free.
    }
    retriever = null;
    openPath = null;
  }

  private static Bitmap scaleDown(Bitmap src, int maxWidth) {
    if (src.getWidth() <= maxWidth) {
      return src;
    }
    final int h = Math.max(1, Math.round(src.getHeight() * (maxWidth / (float) src.getWidth())));
    return Bitmap.createScaledBitmap(src, maxWidth, h, true);
  }

  @Override
  public void onDetachedFromEngine(FlutterPlugin.FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
    executor.execute(this::releaseRetriever);
    executor.shutdown();
  }
}
