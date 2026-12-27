import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as im;
import 'package:material_ui/material_ui.dart';

import 'manga_settings.dart';

/// Removes thin blank borders while preserving the page's internal gutters.
/// A blank page or a broad blank area may be intentional and is kept.
im.Image trimMangaMargins(im.Image image) {
  final width = image.width, height = image.height;
  final horizontalLimit = (width * .15).floor();
  final verticalLimit = (height * .15).floor();

  bool blank(im.Pixel pixel) =>
      pixel.a <= 8 || (pixel.r >= 244 && pixel.g >= 244 && pixel.b >= 244);

  int margin(int limit, bool Function(int) clear) {
    for (var n = 0; n <= limit; n++) {
      if (!clear(n)) return n;
    }
    return 0;
  }

  bool blankColumn(int x) {
    for (var y = 0; y < height; y++) {
      if (!blank(image.getPixel(x, y))) return false;
    }
    return true;
  }

  bool blankRow(int y) {
    for (var x = 0; x < width; x++) {
      if (!blank(image.getPixel(x, y))) return false;
    }
    return true;
  }

  final left = margin(horizontalLimit, blankColumn);
  final top = margin(verticalLimit, blankRow);
  final right = margin(horizontalLimit, (i) => blankColumn(width - 1 - i));
  final bottom = margin(verticalLimit, (i) => blankRow(height - 1 - i));
  if (left + top + right + bottom == 0) return image;
  return im.copyCrop(
    image,
    x: left,
    y: top,
    width: width - left - right,
    height: height - top - bottom,
  );
}

typedef _MangaPixels = ({
  Uint8List bytes,
  int width,
  int height,
  bool crop,
  double sharpness,
  bool forOcr,
});

Uint8List? _processPixels(_MangaPixels pixels) {
  final original = im.Image.fromBytes(
    width: pixels.width,
    height: pixels.height,
    bytes: pixels.bytes.buffer,
    bytesOffset: pixels.bytes.offsetInBytes,
    numChannels: 4,
  );
  final image = pixels.crop ? trimMangaMargins(original) : original;
  if (pixels.sharpness > 0) {
    final strength = pixels.sharpness * .5;
    im.convolution(
      image,
      filter: [
        0,
        -strength,
        0,
        -strength,
        1 + strength * 4,
        -strength,
        0,
        -strength,
        0,
      ],
    );
  } else if (identical(image, original) && !pixels.forOcr) {
    return null;
  }
  return im.encodePng(image, level: 1, filter: im.PngFilter.none);
}

Future<ui.Image?> _decodePage(
  Uint8List bytes, {
  required int width,
  required bool forOcr,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    final scale = [
      1.0,
      width / w,
      16000 / h,
      math.sqrt(6000000 / (w * h)),
    ].reduce(math.min);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * scale).floor()),
      targetHeight: math.max(1, (h * scale).floor()),
    );
    if (codec.frameCount != 1 && !forOcr) return null;
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// Width over height assumed for a page whose picture hasn't come.
const mangaPageRatio = .69;

/// Width over height of an encoded picture, read from its header.
Future<double> mangaPictureRatio(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return descriptor.width / descriptor.height;
  } on Object {
    return mangaPageRatio; // not a picture: the widget says so in its place
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Uses the engine decoder's format and orientation support. The pixel work
/// runs off the UI isolate, with a bounded working image even for tall strips.
/// Animated pages keep their source frames when displayed. OCR takes one frame.
Future<Uint8List?> prepareMangaImage(
  Uint8List bytes, {
  required int width,
  bool crop = false,
  double sharpness = 0,
  bool forOcr = false,
}) async {
  final frame = await _decodePage(bytes, width: width, forOcr: forOcr);
  if (frame == null) return null;
  late _MangaPixels pixels;
  try {
    final data = await frame.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) return null;
    pixels = (
      bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      width: frame.width,
      height: frame.height,
      crop: crop,
      sharpness: sharpness,
      forOcr: forOcr,
    );
  } finally {
    frame.dispose();
  }
  return compute(_processPixels, pixels);
}

/// Serializes heavy filters across the two pages of a spread and widgets
/// prepared just outside the viewport.
Future<void> _pictureJobs = Future.value();

class MangaPicture extends StatefulWidget {
  final Uint8List bytes;
  final MangaImageSettings settings;
  final int cacheWidth;

  /// Width over height; holds the page's room while the picture decodes.
  final double ratio;
  final BoxFit fit;
  final Alignment alignment;
  final String label;
  final ImageErrorWidgetBuilder errorBuilder;

  const MangaPicture({
    super.key,
    required this.bytes,
    required this.settings,
    required this.cacheWidth,
    required this.ratio,
    required this.fit,
    required this.alignment,
    required this.label,
    required this.errorBuilder,
  });

  @override
  State<MangaPicture> createState() => _MangaPictureState();
}

class _MangaPictureState extends State<MangaPicture> {
  Uint8List? _processed;
  Timer? _settled;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(MangaPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newBytes = oldWidget.bytes != widget.bytes;
    if (newBytes) _processed = null;
    if (newBytes ||
        oldWidget.cacheWidth != widget.cacheWidth ||
        oldWidget.settings.crop != widget.settings.crop ||
        oldWidget.settings.sharpness != widget.settings.sharpness) {
      _prepare();
    }
  }

  void _prepare() {
    final request = ++_request;
    _settled?.cancel();
    if (!widget.settings.crop && widget.settings.sharpness == 0) {
      _processed = null;
      return;
    }
    _settled = Timer(const Duration(milliseconds: 120), () {
      _pictureJobs = _pictureJobs.then((_) async {
        if (!mounted || request != _request) return;
        Uint8List? processed;
        try {
          processed = await prepareMangaImage(
            widget.bytes,
            width: widget.cacheWidth,
            crop: widget.settings.crop,
            sharpness: widget.settings.sharpness,
          );
        } on Object {
          // Fall back to the engine's normal image widget and error display.
        }
        if (mounted && request == _request) {
          setState(() => _processed = processed);
        }
      });
    });
  }

  @override
  void dispose() {
    _settled?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picture = Image.memory(
      _processed ?? widget.bytes,
      width: double.infinity,
      fit: widget.fit,
      alignment: widget.alignment,
      gaplessPlayback: true,
      cacheWidth: widget.cacheWidth,
      semanticLabel: widget.label,
      // An undecoded image is 0 high: in the strip, every page after it moved
      // up at once and the scroll ran to another part of the chapter.
      frameBuilder: (_, child, frame, _) =>
          frame == null ? AspectRatio(aspectRatio: widget.ratio) : child,
      errorBuilder: widget.errorBuilder,
    );
    return widget.settings.hasColorAdjustment
        ? ColorFiltered(
            colorFilter: ColorFilter.matrix(widget.settings.colorMatrix),
            child: picture,
          )
        : picture;
  }
}
