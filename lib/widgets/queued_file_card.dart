import 'dart:io';
import 'package:flutter/material.dart';
import '../models/queued_file.dart';
import 'neumorphic_ui.dart';

class QueuedFileCard extends StatelessWidget {
  final QueuedFile file;
  final VoidCallback onRemove;
  final VoidCallback? onTapPreview;
  final bool isLocked;

  const QueuedFileCard({
    super.key,
    required this.file,
    required this.onRemove,
    this.onTapPreview,
    this.isLocked = false,
  });

  (Color, Color) _getColorsForType() {
    final ft = file.fileType;
    if (ft.isPdf) return (Palette.pink, Palette.pinkDark);
    if (ft.isDirectImage) return (Palette.blue, Palette.blueDark);
    if (ft.isCsv) return (Palette.green, Palette.greenDark);
    if (ft.isMarkdown) return (Palette.yellow, Palette.yellowDark);
    if (ft.isSvg) return (Palette.purple, Palette.purpleDark);
    return (kNeuBackground, Palette.ink);
  }

  @override
  Widget build(BuildContext context) {
    final (bgColor, darkColor) = _getColorsForType();
    final pageCount = file.pageCount;

    return GestureDetector(
      onTap: isLocked ? null : onTapPreview,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
        child: NeuContainer(
          color: bgColor,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              children: [
                // 1. Live visual preview area (for ALL formats: images, PDFs,
                //    SVGs, Markdown, CSV, plain text)
                Positioned.fill(
                  bottom: 44,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                    child: _buildPreviewContent(darkColor),
                  ),
                ),

                // 2. Top-left page-count & ready badge
                Positioned(
                  top: 10,
                  left: 10,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (pageCount > 0)
                        _BadgePill(
                          background: Colors.white.withValues(alpha: 0.92),
                          foreground: darkColor,
                          icon: Icons.layers_outlined,
                          label: '$pageCount ${pageCount == 1 ? 'page' : 'pages'}',
                        ),
                      if (file.status == QueuedFileStatus.ready) ...[
                        const SizedBox(width: 6),
                        const _BadgePill(
                          background: Palette.green,
                          foreground: Palette.greenDark,
                          icon: Icons.check_circle,
                          label: 'Printed',
                        ),
                      ],
                    ],
                  ),
                ),

                // 3. Top-right remove button (disabled while printing)
                if (!isLocked)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: GestureDetector(
                      onTap: onRemove,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.92),
                          shape: BoxShape.circle,
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x22000000),
                              blurRadius: 4,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(Icons.close, size: 15, color: darkColor),
                      ),
                    ),
                  ),

                // 4. Status overlay ON TOP of ALL file types (fixes bug where
                //    direct-raster images hid progress & error messages!)
                if (file.status == QueuedFileStatus.rasterizing ||
                    file.status == QueuedFileStatus.encoding ||
                    file.status == QueuedFileStatus.sending ||
                    file.status == QueuedFileStatus.failed)
                  Positioned.fill(
                    bottom: 44,
                    child: _buildStatusOverlay(darkColor),
                  ),

                // 5. Crisp bottom file-name bar
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 44,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.90),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _iconForFileType(),
                          size: 16,
                          color: darkColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            file.fileName,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: darkColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!isLocked && onTapPreview != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.visibility_outlined,
                                size: 14,
                                color: darkColor.withValues(alpha: 0.8),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'Preview',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: darkColor.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          )
                        else
                          Text(
                            file.fileType.displayLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: darkColor.withValues(alpha: 0.75),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewContent(Color darkColor) {
    final previewFilePath =
        file.previewPath ?? (file.fileType.isDirectImage ? file.filePath : null);

    if (previewFilePath != null) {
      return Center(
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1E000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.file(
            File(previewFilePath),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _fallbackIconPreview(darkColor),
          ),
        ),
      );
    }

    if (file.isLoadingPreview) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: darkColor,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Loading preview...',
              style: TextStyle(
                fontSize: 12,
                color: darkColor.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
      );
    }

    return _fallbackIconPreview(darkColor);
  }

  Widget _fallbackIconPreview(Color darkColor) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_iconForFileType(), size: 48, color: darkColor),
          const SizedBox(height: 8),
          Text(
            file.fileType.displayLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: darkColor.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusOverlay(Color darkColor) {
    if (file.status == QueuedFileStatus.failed) {
      return Container(
        color: Palette.pink.withValues(alpha: 0.93),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: Palette.pinkDark,
                size: 36,
              ),
              const SizedBox(height: 8),
              const Text(
                'Print failed',
                style: TextStyle(
                  color: Palette.pinkDark,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                file.errorMessage ?? 'Could not print this file.',
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Palette.pinkDark,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final stageLabel = file.statusDetail ??
        switch (file.status) {
          QueuedFileStatus.rasterizing => 'Rendering pages...',
          QueuedFileStatus.encoding => 'Encoding PCL 5e...',
          QueuedFileStatus.sending => 'Sending to printer...',
          _ => 'Working...',
        };

    return Container(
      color: Colors.white.withValues(alpha: 0.88),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.6,
                color: darkColor,
                value: file.progress > 0.05 ? file.progress : null,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              stageLabel,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: darkColor,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: file.progress > 0 ? file.progress : null,
                minHeight: 5,
                backgroundColor: darkColor.withValues(alpha: 0.15),
                valueColor: AlwaysStoppedAnimation<Color>(darkColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconForFileType() {
    final ft = file.fileType;
    if (ft.isPdf) return Icons.picture_as_pdf;
    if (ft.isDirectImage) return Icons.image;
    if (ft.isCsv) return Icons.table_chart;
    if (ft.isMarkdown) return Icons.article;
    if (ft.isSvg) return Icons.brush;
    return Icons.description;
  }
}

class _BadgePill extends StatelessWidget {
  final Color background;
  final Color foreground;
  final IconData icon;
  final String label;

  const _BadgePill({
    required this.background,
    required this.foreground,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1C000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: foreground),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}
