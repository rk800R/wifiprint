import 'dart:io';
import 'package:flutter/material.dart';
import '../models/queued_file.dart';
import '../models/file_type.dart';
import 'neumorphic_ui.dart';

class QueuedFileCard extends StatelessWidget {
  final QueuedFile file;
  final VoidCallback onRemove;

  const QueuedFileCard({
    super.key,
    required this.file,
    required this.onRemove,
  });

  (Color, Color) _getColorsForExtension(String ext) {
    switch (ext) {
      case 'pdf': return (Palette.pink, Palette.pinkDark);
      case 'png': case 'jpg': case 'jpeg': case 'bmp': case 'gif': case 'webp': case 'tif': case 'tiff':
        return (Palette.blue, Palette.blueDark);
      case 'csv': return (Palette.green, Palette.greenDark);
      case 'md': return (Palette.yellow, Palette.yellowDark);
      case 'svg': return (Palette.purple, Palette.purpleDark);
      default: return (kNeuBackground, Colors.black54);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (bgColor, darkColor) = _getColorsForExtension(file.fileType.extension);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 24),
      child: NeuContainer(
        color: bgColor,
        child: Stack(
          children: [
            Positioned.fill(child: _buildPreviewArea(context, darkColor)),
            Positioned(
              top: 12,
              right: 12,
              child: GestureDetector(
                onTap: onRemove,
                child: NeuContainer(
                  pressed: true,
                  color: bgColor,
                  padding: const EdgeInsets.all(4),
                  borderRadius: 16,
                  child: Icon(Icons.close, size: 16, color: darkColor),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: bgColor.withValues(alpha: 0.8),
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(16),
                    bottomRight: Radius.circular(16),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        file.fileName,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: darkColor),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      file.fileType.displayLabel,
                      style: TextStyle(fontSize: 11, color: darkColor.withValues(alpha: 0.7)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewArea(BuildContext context, Color darkColor) {
    // If the file is an image (directRaster strategy), render it directly inside the card
    if (file.fileType.strategy == RenderStrategy.directRaster) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.file(
          File(file.filePath),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (context, error, stackTrace) {
            return Center(child: Icon(Icons.broken_image, size: 48, color: darkColor));
          },
        ),
      );
    }

    if (file.status == QueuedFileStatus.ready) {
      return Center(child: Icon(Icons.check_circle, size: 48, color: darkColor));
    }

    if (file.status == QueuedFileStatus.encoding) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.transform, size: 40, color: darkColor),
            const SizedBox(height: 8),
            Text('Encoding...', style: TextStyle(color: darkColor, fontSize: 12)),
          ],
        ),
      );
    }

    if (file.status == QueuedFileStatus.sending) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: darkColor)),
            const SizedBox(height: 8),
            Text('Sending to printer...', style: TextStyle(color: darkColor, fontSize: 12)),
          ],
        ),
      );
    }

    if (file.status == QueuedFileStatus.failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline, color: darkColor, size: 40),
              const SizedBox(height: 8),
              Text(
                file.errorMessage ?? 'Failed to prepare.',
                textAlign: TextAlign.center,
                style: TextStyle(color: darkColor, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(_iconForExtension(file.fileType.extension), size: 48, color: darkColor),
          const SizedBox(height: 16),
          if (file.status == QueuedFileStatus.rasterizing)
            SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: darkColor))
          else
            Text(
              file.fileName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: darkColor.withValues(alpha: 0.8)),
            ),
        ],
      ),
    );
  }

  IconData _iconForExtension(String ext) {
    switch (ext) {
      case 'pdf': return Icons.picture_as_pdf;
      case 'png': case 'jpg': case 'jpeg': case 'bmp': case 'gif': case 'webp': case 'tif': case 'tiff':
        return Icons.image;
      case 'csv': return Icons.table_chart;
      case 'md': return Icons.article;
      case 'svg': return Icons.brush;
      default: return Icons.insert_drive_file;
    }
  }
}