// In the browser, a proof photo is shrunk by the browser itself (decode, resize and JPEG on a
// canvas): fast, and it turns phone photos the right way up. Doing it in Dart on the web froze
// the page for many seconds on a phone photo.
import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// [bytes] as a JPEG no bigger than [side] pixels on its long edge, or null if the browser can't
/// read it.
Future<Uint8List?> shrinkPhoto(Uint8List bytes, {required int side, required double quality}) async {
  try {
    final bitmap = await web.window.createImageBitmap(web.Blob([bytes.toJS].toJS)).toDart;
    final scale = math.min(1.0, side / math.max(bitmap.width, bitmap.height));
    final w = math.max(1, (bitmap.width * scale).round());
    final h = math.max(1, (bitmap.height * scale).round());
    final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
      ..width = w
      ..height = h;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D
      ..fillStyle = 'white'.toJS // transparent screenshots get a white background in JPEG
      ..fillRect(0, 0, w, h)
      ..drawImage(bitmap, 0, 0, w, h);
    bitmap.close();
    final done = Completer<web.Blob?>();
    canvas.toBlob(((web.Blob? b) => done.complete(b)).toJS, 'image/jpeg', quality.toJS);
    final blob = await done.future;
    ctx.clearRect(0, 0, w, h);
    if (blob == null) return null;
    return (await blob.arrayBuffer().toDart).toDart.asUint8List();
  } catch (_) {
    return null;
  }
}
