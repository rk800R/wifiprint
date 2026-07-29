import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;

/// Renders an arbitrary widget tree to a PNG-decoded [img.Image] without
/// it ever being visible on screen. This is how Markdown/CSV/plain-text
/// content becomes a bitmap the PCL encoder can consume, since none of
/// those formats have a native "render to bytes" API on their own.
///
/// AGENT TODO: this uses the standard Flutter "render off-screen" trick
/// (RenderRepaintBoundary attached to a manually-pumped pipeline owner).
/// Verify this against the current Flutter version pinned in pubspec.yaml
/// — the exact API (RenderView/PipelineOwner setup) has shifted slightly
/// across Flutter versions.
class OffscreenRenderHelper {
  static Future<img.Image> renderWidgetToImage({
    required Widget widget,
    required double width,
    required double height,
    double pixelRatio = 1.0,
  }) async {
    final repaintBoundary = RenderRepaintBoundary();

    final logicalSize = Size(width, height);
    final physicalSize = Size(width * pixelRatio, height * pixelRatio);

    final renderView = RenderView(
      view: WidgetsBinding.instance.platformDispatcher.views.first,
      configuration: ViewConfiguration(
        physicalConstraints: BoxConstraints.tight(physicalSize),
        logicalConstraints: BoxConstraints.tight(logicalSize),
        devicePixelRatio: pixelRatio,
      ),
      child: RenderPositionedBox(
        alignment: Alignment.center,
        child: repaintBoundary,
      ),
    );

    final pipelineOwner = PipelineOwner();
    final buildOwner = BuildOwner(focusManager: FocusManager());

    pipelineOwner.rootNode = renderView;
    renderView.prepareInitialFrame();

    final rootElement = RenderObjectToWidgetAdapter<RenderBox>(
      container: repaintBoundary,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: width, height: height, child: widget),
      ),
    ).attachToRenderTree(buildOwner);

    buildOwner.buildScope(rootElement);
    buildOwner.finalizeTree();

    pipelineOwner.flushLayout();
    pipelineOwner.flushCompositingBits();
    pipelineOwner.flushPaint();

    final uiImage = await repaintBoundary.toImage(pixelRatio: pixelRatio);
    final byteData =
        await uiImage.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw Exception('Failed to capture offscreen render to PNG bytes.');
    }
    final decoded = img.decodePng(byteData.buffer.asUint8List());
    if (decoded == null) {
      throw Exception('Captured PNG bytes could not be decoded.');
    }
    return decoded;
  }
}