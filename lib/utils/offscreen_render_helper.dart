import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;

/// Renders an arbitrary Flutter widget tree to a PNG-decoded [img.Image]
/// without ever mounting it on screen.
///
/// Properly supplies [MediaQuery], [Directionality], a high-contrast print
/// [Theme], and a white [Material] surface so widgets like [MarkdownBody],
/// [Table], and [Text] render cleanly with zero missing-ancestor errors.
///
/// Also supports intrinsic-height flow widgets (such as multi-page Markdown)
/// while respecting GPU maximum texture height limits via safe tiling.
class OffscreenRenderHelper {
  /// Maximum safe texture dimension (px) across Android GPUs (even older Mali
  /// / Adreno GPUs cap textures at 4096 or 8192 px).
  static const int maxSafeTextureDimPx = 4096;

  /// Clean pure-black-on-white print theme for offscreen widget rendering.
  static ThemeData get printTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: Colors.white,
        canvasColor: Colors.white,
        colorScheme: const ColorScheme.light(
          primary: Colors.black,
          onPrimary: Colors.white,
          surface: Colors.white,
          onSurface: Colors.black,
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: Colors.black, fontSize: 12, height: 1.45),
          bodyMedium: TextStyle(color: Colors.black, fontSize: 11, height: 1.45),
          bodySmall: TextStyle(color: Colors.black87, fontSize: 9.5, height: 1.4),
        ),
      );

  /// Renders [widget] at fixed logical dimensions [width] x [height] with
  /// scale [pixelRatio].
  static Future<img.Image> renderWidgetToImage({
    required Widget widget,
    required double width,
    required double height,
    double pixelRatio = 2.0,
  }) async {
    final safeRatio = _clampPixelRatio(width, height, pixelRatio);
    return _captureOffscreen(
      widget: SizedBox(width: width, height: height, child: widget),
      logicalSize: Size(width, height),
      pixelRatio: safeRatio,
    );
  }

  /// Renders a variable-height flow widget (e.g. [MarkdownBody]) at logical
  /// [pageWidthPt] and returns one or more bitmap strips capped safely below
  /// [maxSafeTextureDimPx] so even very long documents never exceed GPU
  /// texture limits.
  static Future<List<img.Image>> renderFlowWidgetToStrips({
    required Widget widget,
    required double widthPt,
    required double pixelRatio,
  }) async {
    final effectiveRatio = _clampWidthPixelRatio(widthPt, pixelRatio);

    // 1. Measure intrinsic content height at fixed width.
    final measuredHeight = _measureWidgetHeight(
      widget: widget,
      width: widthPt,
      pixelRatio: effectiveRatio,
    );

    final totalHeightPt = math.max(measuredHeight, 10.0);
    final maxStripHeightPt = (maxSafeTextureDimPx / effectiveRatio).floorToDouble();

    if (totalHeightPt <= maxStripHeightPt) {
      final full = await _captureOffscreen(
        widget: SizedBox(
          width: widthPt,
          height: totalHeightPt,
          child: ColoredBox(color: Colors.white, child: widget),
        ),
        logicalSize: Size(widthPt, totalHeightPt),
        pixelRatio: effectiveRatio,
      );
      return [full];
    }

    // 2. For very long documents, tile vertically with Transform.translate so
    //    every individual GPU texture stays safely <= maxSafeTextureDimPx.
    final strips = <img.Image>[];
    var offsetY = 0.0;
    while (offsetY < totalHeightPt) {
      final stripH = math.min(maxStripHeightPt, totalHeightPt - offsetY);
      final strip = await _captureOffscreen(
        widget: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: widthPt,
            maxWidth: widthPt,
            minHeight: totalHeightPt,
            maxHeight: totalHeightPt,
            child: Transform.translate(
              offset: Offset(0, -offsetY),
              child: SizedBox(
                width: widthPt,
                height: totalHeightPt,
                child: ColoredBox(color: Colors.white, child: widget),
              ),
            ),
          ),
        ),
        logicalSize: Size(widthPt, stripH),
        pixelRatio: effectiveRatio,
      );
      strips.add(strip);
      offsetY += stripH;
    }

    return strips;
  }

  static double _measureWidgetHeight({
    required Widget widget,
    required double width,
    required double pixelRatio,
  }) {
    final repaintBoundary = RenderRepaintBoundary();
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final renderView = RenderView(
      view: view,
      configuration: ViewConfiguration(
        physicalConstraints: BoxConstraints(
          minWidth: width * pixelRatio,
          maxWidth: width * pixelRatio,
          minHeight: 0,
          maxHeight: double.infinity,
        ),
        logicalConstraints: BoxConstraints(
          minWidth: width,
          maxWidth: width,
          minHeight: 0,
          maxHeight: double.infinity,
        ),
        devicePixelRatio: pixelRatio,
      ),
      child: RenderPositionedBox(
        alignment: Alignment.topLeft,
        child: repaintBoundary,
      ),
    );

    final pipelineOwner = PipelineOwner();
    final buildOwner = BuildOwner(focusManager: FocusManager());
    pipelineOwner.rootNode = renderView;
    renderView.prepareInitialFrame();

    final rootElement = RenderObjectToWidgetAdapter<RenderBox>(
      container: repaintBoundary,
      child: _wrapForOffscreen(
        logicalSize: Size(width, 100000),
        pixelRatio: pixelRatio,
        child: SizedBox(width: width, child: widget),
      ),
    ).attachToRenderTree(buildOwner);

    try {
      buildOwner.buildScope(rootElement);
      buildOwner.finalizeTree();
      pipelineOwner.flushLayout();
      return repaintBoundary.size.height;
    } finally {
      // Detach cleanly so no FocusNodes or RenderObjects leak.
      RenderObjectToWidgetAdapter<RenderBox>(
        container: repaintBoundary,
      ).attachToRenderTree(buildOwner, rootElement);
      buildOwner.finalizeTree();
      pipelineOwner.rootNode = null;
      renderView.dispose();
      pipelineOwner.dispose();
    }
  }

  static Future<img.Image> _captureOffscreen({
    required Widget widget,
    required Size logicalSize,
    required double pixelRatio,
  }) async {
    final repaintBoundary = RenderRepaintBoundary();
    final physicalSize = Size(
      logicalSize.width * pixelRatio,
      logicalSize.height * pixelRatio,
    );
    final view = WidgetsBinding.instance.platformDispatcher.views.first;

    final renderView = RenderView(
      view: view,
      configuration: ViewConfiguration(
        physicalConstraints: BoxConstraints.tight(physicalSize),
        logicalConstraints: BoxConstraints.tight(logicalSize),
        devicePixelRatio: pixelRatio,
      ),
      child: RenderPositionedBox(
        alignment: Alignment.topLeft,
        child: repaintBoundary,
      ),
    );

    final pipelineOwner = PipelineOwner();
    final buildOwner = BuildOwner(focusManager: FocusManager());
    pipelineOwner.rootNode = renderView;
    renderView.prepareInitialFrame();

    final rootElement = RenderObjectToWidgetAdapter<RenderBox>(
      container: repaintBoundary,
      child: _wrapForOffscreen(
        logicalSize: logicalSize,
        pixelRatio: pixelRatio,
        child: widget,
      ),
    ).attachToRenderTree(buildOwner);

    ui.Image? uiImage;
    try {
      buildOwner.buildScope(rootElement);
      buildOwner.finalizeTree();

      pipelineOwner.flushLayout();
      pipelineOwner.flushCompositingBits();
      pipelineOwner.flushPaint();

      uiImage = await repaintBoundary.toImage(pixelRatio: pixelRatio);
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('Failed to capture offscreen render to PNG bytes.');
      }
      final decoded = img.decodePng(byteData.buffer.asUint8List());
      if (decoded == null) {
        throw Exception('Captured PNG bytes could not be decoded.');
      }
      return decoded;
    } finally {
      uiImage?.dispose();
      RenderObjectToWidgetAdapter<RenderBox>(
        container: repaintBoundary,
      ).attachToRenderTree(buildOwner, rootElement);
      buildOwner.finalizeTree();
      pipelineOwner.rootNode = null;
      renderView.dispose();
      pipelineOwner.dispose();
    }
  }

  static Widget _wrapForOffscreen({
    required Size logicalSize,
    required double pixelRatio,
    required Widget child,
  }) {
    return MediaQuery(
      data: MediaQueryData(
        size: logicalSize,
        devicePixelRatio: pixelRatio,
        textScaler: TextScaler.noScaling,
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Theme(
          data: printTheme,
          child: Material(
            color: Colors.white,
            child: child,
          ),
        ),
      ),
    );
  }

  static double _clampWidthPixelRatio(double width, double desiredRatio) {
    if (width <= 0) return desiredRatio;
    final maxForWidth = maxSafeTextureDimPx / width;
    return math.min(desiredRatio, maxForWidth).clamp(1.0, desiredRatio);
  }

  static double _clampPixelRatio(
    double width,
    double height,
    double desiredRatio,
  ) {
    final maxDim = math.max(width, height);
    if (maxDim <= 0) return desiredRatio;
    final maxAllowed = maxSafeTextureDimPx / maxDim;
    return math.min(desiredRatio, maxAllowed).clamp(0.5, desiredRatio);
  }
}
