package dev.blob.editor;

import android.graphics.SurfaceTexture;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES11Ext;
import android.opengl.GLES20;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.view.Surface;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/**
 * Decodes a video in order for playback, which needs no key frames after the first. Frames are
 * scaled and turned upright on the GPU.
 *
 * <p>Use and close it on one thread: the GL context belongs to the thread that made it.
 */
final class FrameDecoder {
  /** Longest wait for the decoder before giving up on it. */
  private static final long STALL_MS = 3000;

  /** Longest wait for a following frame when one is already good enough to show. */
  private static final long LOOKAHEAD_MS = 50;

  /** A decoder slower than the video shows what it has this often instead of falling silent. */
  private static final long CATCH_UP_MS = 100;

  /** Playback that resumes this close to where it stopped goes on without a seek. */
  private static final long RESUME_US = 500_000;

  private static final String VERTEX =
      "attribute vec2 position; attribute vec2 source; uniform mat4 crop; uniform vec2 pixel;"
          + "varying vec2 at; varying vec2 dx; varying vec2 dy;"
          + "void main() {"
          + "  gl_Position = vec4(position, 0.0, 1.0);"
          + "  at = (crop * vec4(source, 0.0, 1.0)).xy;"
          + "  dx = (crop * vec4(pixel.x, 0.0, 0.0, 0.0)).xy * 0.25;"
          + "  dy = (crop * vec4(0.0, pixel.y, 0.0, 0.0)).xy * 0.25;"
          + "}";

  /** Four samples per pixel, so large videos do not shimmer when scaled down. */
  private static final String FRAGMENT =
      "#extension GL_OES_EGL_image_external : require\n"
          + "precision mediump float;"
          + "uniform samplerExternalOES frame;"
          + "varying highp vec2 at; varying highp vec2 dx; varying highp vec2 dy;"
          + "void main() {"
          + "  vec3 sum = texture2D(frame, at - dx - dy).rgb + texture2D(frame, at + dx - dy).rgb"
          + "    + texture2D(frame, at - dx + dy).rgb + texture2D(frame, at + dx + dy).rgb;"
          + "  gl_FragColor = vec4(sum * 0.25, 1.0);"
          + "}";

  final String path;
  final int width;
  final int height;

  private final MediaExtractor extractor = new MediaExtractor();
  private final MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
  private final Semaphore arrived = new Semaphore(0);
  private final float[] crop = new float[16];
  private final ByteBuffer pixels;
  private MediaCodec codec;
  private HandlerThread callbacks;
  private SurfaceTexture texture;
  private Surface surface;
  private EGLDisplay display = EGL14.EGL_NO_DISPLAY;
  private EGLContext context = EGL14.EGL_NO_CONTEXT;
  private EGLSurface target = EGL14.EGL_NO_SURFACE;
  private int cropLocation;

  /** Decoded but not shown yet, because it belongs to a later moment. -1 when there is none. */
  private int next = -1;

  private long nextUs;

  /** Time of the frame returned last. -1 after a seek. */
  private long shownUs = -1;

  /** Moment asked for last. An earlier one needs a seek. */
  private long askedUs;

  private boolean started;
  private boolean inputDone;
  private boolean outputDone;

  FrameDecoder(String path, int maxWidth) throws IOException {
    this.path = path;
    try {
      extractor.setDataSource(path);
      final MediaFormat format = selectVideo();
      final int rotation =
          format.containsKey("rotation-degrees") ? format.getInteger("rotation-degrees") : 0;
      final int codedWidth = format.getInteger(MediaFormat.KEY_WIDTH);
      final int codedHeight = format.getInteger(MediaFormat.KEY_HEIGHT);
      final boolean sideways = rotation % 180 != 0;
      final int shownWidth = sideways ? codedHeight : codedWidth;
      final int shownHeight = sideways ? codedWidth : codedHeight;
      width = Math.min(maxWidth, shownWidth);
      height = Math.max(1, Math.round(shownHeight * (width / (float) shownWidth)));
      pixels = ByteBuffer.allocateDirect(width * height * 4).order(ByteOrder.nativeOrder());

      openGl(rotation, sideways);

      // Turned in the shader instead, because not every decoder does it.
      format.setInteger("rotation-degrees", 0);
      if (Build.VERSION.SDK_INT >= 31) {
        format.setInteger(
            MediaFormat.KEY_COLOR_TRANSFER_REQUEST, MediaFormat.COLOR_TRANSFER_SDR_VIDEO);
      }
      codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
      codec.configure(format, surface, null, 0);
      codec.start();
    } catch (IOException | RuntimeException e) {
      close();
      throw e;
    }
  }

  private MediaFormat selectVideo() throws IOException {
    for (int i = 0; i < extractor.getTrackCount(); i++) {
      final MediaFormat format = extractor.getTrackFormat(i);
      final String mime = format.getString(MediaFormat.KEY_MIME);
      if (mime != null && mime.startsWith("video/")) {
        extractor.selectTrack(i);
        return format;
      }
    }
    throw new IOException("no video track");
  }

  /**
   * RGBA pixels of the frame on screen at [timeUs], or null when that is still the one returned
   * last. Cheap as long as the time moves forward. [start] marks the first frame after pressing
   * Play, which may be far from the last one.
   */
  byte[] frameAt(long timeUs, boolean start) throws IOException {
    final boolean seek =
        !started || timeUs < askedUs || (start && timeUs - askedUs > RESUME_US);
    if (seek) {
      seekTo(timeUs);
    }
    askedUs = timeUs;
    final long begin = SystemClock.elapsedRealtime();
    long progress = begin;
    int best = -1;
    long bestUs = 0;
    while (true) {
      if (next < 0 && !outputDone) {
        feed();
        takeOutput();
      }
      final long now = SystemClock.elapsedRealtime();
      if (next >= 0) {
        if (nextUs > timeUs && (best >= 0 || shownUs >= 0)) {
          break;
        }
        if (best >= 0) {
          codec.releaseOutputBuffer(best, false);
        }
        best = next;
        bestUs = nextUs;
        next = -1;
        progress = now;
        // After a seek, frames on the way there are not worth showing.
        if (bestUs > timeUs || (!seek && now - begin > CATCH_UP_MS)) {
          break;
        }
      } else if (outputDone) {
        break;
      } else if (now - progress > (best >= 0 ? LOOKAHEAD_MS : STALL_MS)) {
        if (best >= 0) {
          break;
        }
        throw new IOException("the decoder stopped answering");
      }
    }
    if (best < 0) {
      if (shownUs < 0) {
        throw new IOException("could not decode video frame");
      }
      return null;
    }
    shownUs = bestUs;
    return draw(best);
  }

  private void seekTo(long timeUs) {
    extractor.seekTo(timeUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
    if (started) {
      codec.flush();
    }
    started = true;
    inputDone = false;
    outputDone = false;
    next = -1;
    shownUs = -1;
  }

  private void feed() {
    while (!inputDone) {
      final int index = codec.dequeueInputBuffer(0);
      if (index < 0) {
        return;
      }
      final int size = extractor.readSampleData(codec.getInputBuffer(index), 0);
      if (size < 0) {
        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
        inputDone = true;
      } else {
        codec.queueInputBuffer(index, 0, size, extractor.getSampleTime(), 0);
        extractor.advance();
      }
    }
  }

  private void takeOutput() {
    final int index = codec.dequeueOutputBuffer(info, 5000);
    if (index < 0) {
      return;
    }
    outputDone = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
    if (info.size == 0) {
      codec.releaseOutputBuffer(index, false);
      return;
    }
    next = index;
    nextUs = info.presentationTimeUs;
  }

  private byte[] draw(int index) throws IOException {
    arrived.drainPermits();
    codec.releaseOutputBuffer(index, true);
    try {
      if (!arrived.tryAcquire(STALL_MS, TimeUnit.MILLISECONDS)) {
        throw new IOException("the decoded frame did not arrive");
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException(e);
    }
    texture.updateTexImage();
    texture.getTransformMatrix(crop);
    GLES20.glUniformMatrix4fv(cropLocation, 1, false, crop, 0);
    GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4);
    pixels.rewind();
    GLES20.glReadPixels(
        0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels);
    final int error = GLES20.glGetError();
    if (error != GLES20.GL_NO_ERROR) {
      throw new IOException("GL error " + error);
    }
    final byte[] out = new byte[width * height * 4];
    pixels.rewind();
    pixels.get(out);
    return out;
  }

  private void openGl(int rotation, boolean sideways) throws IOException {
    display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    final int[] version = new int[2];
    check(EGL14.eglInitialize(display, version, 0, version, 1));
    final EGLConfig[] configs = new EGLConfig[1];
    final int[] count = new int[1];
    final int[] wanted = {
      EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
      EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
      EGL14.EGL_RED_SIZE, 8,
      EGL14.EGL_GREEN_SIZE, 8,
      EGL14.EGL_BLUE_SIZE, 8,
      EGL14.EGL_ALPHA_SIZE, 8,
      EGL14.EGL_NONE
    };
    check(EGL14.eglChooseConfig(display, wanted, 0, configs, 0, 1, count, 0) && count[0] > 0);
    context =
        EGL14.eglCreateContext(
            display,
            configs[0],
            EGL14.EGL_NO_CONTEXT,
            new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE},
            0);
    check(context != EGL14.EGL_NO_CONTEXT);
    target =
        EGL14.eglCreatePbufferSurface(
            display,
            configs[0],
            new int[] {EGL14.EGL_WIDTH, width, EGL14.EGL_HEIGHT, height, EGL14.EGL_NONE},
            0);
    check(target != EGL14.EGL_NO_SURFACE);
    check(EGL14.eglMakeCurrent(display, target, target, context));

    final int program = GLES20.glCreateProgram();
    GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER, VERTEX));
    GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT));
    GLES20.glLinkProgram(program);
    final int[] linked = new int[1];
    GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, linked, 0);
    check(linked[0] != 0);
    GLES20.glUseProgram(program);
    GLES20.glViewport(0, 0, width, height);
    cropLocation = GLES20.glGetUniformLocation(program, "crop");
    GLES20.glUniform2f(
        GLES20.glGetUniformLocation(program, "pixel"),
        1f / (sideways ? height : width),
        1f / (sideways ? width : height));

    // Rows are read bottom first, so the top of the picture goes at the bottom.
    attribute(program, "position", new float[] {-1, -1, 1, -1, -1, 1, 1, 1});
    attribute(program, "source", corners(rotation));

    final int[] name = new int[1];
    GLES20.glGenTextures(1, name, 0);
    GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, name[0]);
    for (int filter : new int[] {GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER}) {
      GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, filter, GLES20.GL_LINEAR);
    }
    for (int wrap : new int[] {GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_TEXTURE_WRAP_T}) {
      GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, wrap, GLES20.GL_CLAMP_TO_EDGE);
    }
    callbacks = new HandlerThread("blob_editor frames");
    callbacks.start();
    texture = new SurfaceTexture(name[0]);
    texture.setOnFrameAvailableListener(
        t -> arrived.release(), new Handler(callbacks.getLooper()));
    surface = new Surface(texture);
  }

  /**
   * Where the shown picture's top left, top right, bottom left and bottom right are in the stored
   * one, measured from its bottom left.
   */
  private static float[] corners(int rotation) {
    switch (((rotation % 360) + 360) % 360) {
      case 90:
        return new float[] {0, 0, 0, 1, 1, 0, 1, 1};
      case 180:
        return new float[] {1, 0, 0, 0, 1, 1, 0, 1};
      case 270:
        return new float[] {1, 1, 1, 0, 0, 1, 0, 0};
      default:
        return new float[] {0, 1, 1, 1, 0, 0, 1, 0};
    }
  }

  private static void attribute(int program, String name, float[] values) {
    final FloatBuffer buffer =
        ByteBuffer.allocateDirect(values.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
    buffer.put(values).rewind();
    final int location = GLES20.glGetAttribLocation(program, name);
    GLES20.glEnableVertexAttribArray(location);
    GLES20.glVertexAttribPointer(location, 2, GLES20.GL_FLOAT, false, 0, buffer);
  }

  private static int shader(int type, String source) throws IOException {
    final int shader = GLES20.glCreateShader(type);
    GLES20.glShaderSource(shader, source);
    GLES20.glCompileShader(shader);
    final int[] compiled = new int[1];
    GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compiled, 0);
    if (compiled[0] == 0) {
      throw new IOException(GLES20.glGetShaderInfoLog(shader));
    }
    return shader;
  }

  private static void check(boolean ok) throws IOException {
    if (!ok) {
      throw new IOException("EGL error " + EGL14.eglGetError());
    }
  }

  /** Safe to call on a decoder that only opened halfway. */
  void close() {
    if (codec != null) {
      try {
        codec.release();
      } catch (RuntimeException ignored) {
        // Nothing left to free.
      }
      codec = null;
    }
    extractor.release();
    if (surface != null) {
      surface.release();
      surface = null;
    }
    if (texture != null) {
      texture.release();
      texture = null;
    }
    if (callbacks != null) {
      callbacks.quitSafely();
      callbacks = null;
    }
    if (display != EGL14.EGL_NO_DISPLAY) {
      EGL14.eglMakeCurrent(
          display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
      if (target != EGL14.EGL_NO_SURFACE) {
        EGL14.eglDestroySurface(display, target);
      }
      if (context != EGL14.EGL_NO_CONTEXT) {
        EGL14.eglDestroyContext(display, context);
      }
      EGL14.eglReleaseThread();
      display = EGL14.EGL_NO_DISPLAY;
    }
  }
}
