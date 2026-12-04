/// Every file extension the app knows about, split into:
///  - directRaster : decode straight to a pixel buffer (image package)
///  - widgetRender  : build a real Flutter widget tree, then rasterize it
///  - rejected      : no faithful renderer exists on-device -> app refuses to print it
///
/// IMPORTANT (per product decision): validation is EXTENSION-BASED ONLY for v1.
/// No magic-byte sniffing. Keep it that way unless explicitly asked to change it.
library;

enum RenderStrategy { directRaster, widgetRender, rejected }

class SupportedFileType {
  final String extension; // lowercase, no dot
  final RenderStrategy strategy;
  final String displayLabel;

  const SupportedFileType(this.extension, this.strategy, this.displayLabel);

  bool get isDirectImage => strategy == RenderStrategy.directRaster;
  bool get isPdf => extension == 'pdf';
  bool get isSvg => extension == 'svg';
  bool get isCsv => extension == 'csv';
  bool get isMarkdown => extension == 'md' || extension == 'markdown';
  bool get isPlainText =>
      strategy == RenderStrategy.widgetRender &&
      !isPdf &&
      !isSvg &&
      !isCsv &&
      !isMarkdown;
}

/// Single source of truth for format support. The file validator, the
/// preview screen, and the rasterizer service should ALL read from this
/// map rather than hardcoding extension lists independently.
const Map<String, SupportedFileType> kSupportedFileTypes = {
  // --- Tier 1: direct raster decode ---
  'png':  SupportedFileType('png',  RenderStrategy.directRaster, 'PNG Image'),
  'jpg':  SupportedFileType('jpg',  RenderStrategy.directRaster, 'JPEG Image'),
  'jpeg': SupportedFileType('jpeg', RenderStrategy.directRaster, 'JPEG Image'),
  'bmp':  SupportedFileType('bmp',  RenderStrategy.directRaster, 'Bitmap Image'),
  'gif':  SupportedFileType('gif',  RenderStrategy.directRaster, 'GIF Image'),
  'webp': SupportedFileType('webp', RenderStrategy.directRaster, 'WebP Image'),
  'tif':  SupportedFileType('tif',  RenderStrategy.directRaster, 'TIFF Image'),
  'tiff': SupportedFileType('tiff', RenderStrategy.directRaster, 'TIFF Image'),

  // --- Tier 2: widget-tree / document render, then rasterize ---
  'pdf':      SupportedFileType('pdf',      RenderStrategy.widgetRender, 'PDF Document'),
  'svg':      SupportedFileType('svg',      RenderStrategy.widgetRender, 'SVG Image'),
  'md':       SupportedFileType('md',       RenderStrategy.widgetRender, 'Markdown Document'),
  'markdown': SupportedFileType('markdown', RenderStrategy.widgetRender, 'Markdown Document'),
  'txt':      SupportedFileType('txt',      RenderStrategy.widgetRender, 'Text File'),
  'log':      SupportedFileType('log',      RenderStrategy.widgetRender, 'Log File'),
  'csv':      SupportedFileType('csv',      RenderStrategy.widgetRender, 'CSV Spreadsheet'),
  // Plain-text-as-code / structured config, rendered monospace & paginated
  'json': SupportedFileType('json', RenderStrategy.widgetRender, 'JSON File'),
  'dart': SupportedFileType('dart', RenderStrategy.widgetRender, 'Dart Source'),
  'py':   SupportedFileType('py',   RenderStrategy.widgetRender, 'Python Source'),
  'js':   SupportedFileType('js',   RenderStrategy.widgetRender, 'JavaScript Source'),
  'ts':   SupportedFileType('ts',   RenderStrategy.widgetRender, 'TypeScript Source'),
  'jsx':  SupportedFileType('jsx',  RenderStrategy.widgetRender, 'JSX Source'),
  'tsx':  SupportedFileType('tsx',  RenderStrategy.widgetRender, 'TSX Source'),
  'java': SupportedFileType('java', RenderStrategy.widgetRender, 'Java Source'),
  'kt':   SupportedFileType('kt',   RenderStrategy.widgetRender, 'Kotlin Source'),
  'c':    SupportedFileType('c',    RenderStrategy.widgetRender, 'C Source'),
  'cpp':  SupportedFileType('cpp',  RenderStrategy.widgetRender, 'C++ Source'),
  'h':    SupportedFileType('h',    RenderStrategy.widgetRender, 'Header File'),
  'css':  SupportedFileType('css',  RenderStrategy.widgetRender, 'CSS Stylesheet'),
  'sql':  SupportedFileType('sql',  RenderStrategy.widgetRender, 'SQL Script'),
  'sh':   SupportedFileType('sh',   RenderStrategy.widgetRender, 'Shell Script'),
  'xml':  SupportedFileType('xml',  RenderStrategy.widgetRender, 'XML File'),
  'yaml': SupportedFileType('yaml', RenderStrategy.widgetRender, 'YAML File'),
  'yml':  SupportedFileType('yml',  RenderStrategy.widgetRender, 'YAML File'),
  'toml': SupportedFileType('toml', RenderStrategy.widgetRender, 'TOML File'),
  'ini':  SupportedFileType('ini',  RenderStrategy.widgetRender, 'INI Config'),
  'conf': SupportedFileType('conf', RenderStrategy.widgetRender, 'Config File'),
  'cfg':  SupportedFileType('cfg',  RenderStrategy.widgetRender, 'Config File'),

  // --- Tier 3: explicitly rejected (no faithful on-device renderer) ---
  'docx': SupportedFileType('docx', RenderStrategy.rejected, 'Word Document'),
  'doc':  SupportedFileType('doc',  RenderStrategy.rejected, 'Word Document (Legacy)'),
  'pptx': SupportedFileType('pptx', RenderStrategy.rejected, 'PowerPoint Presentation'),
  'ppt':  SupportedFileType('ppt',  RenderStrategy.rejected, 'PowerPoint Presentation (Legacy)'),
  'xlsx': SupportedFileType('xlsx', RenderStrategy.rejected, 'Excel Spreadsheet'),
  'xls':  SupportedFileType('xls',  RenderStrategy.rejected, 'Excel Spreadsheet (Legacy)'),
  'epub': SupportedFileType('epub', RenderStrategy.rejected, 'EPUB eBook'),
  'html': SupportedFileType('html', RenderStrategy.rejected, 'HTML Document'),
  'htm':  SupportedFileType('htm',  RenderStrategy.rejected, 'HTML Document'),
};

/// Returns null if the extension is completely unknown to the app
/// (treat unknown == rejected in the UI, but keep the distinction here
/// in case you want a different message for "unknown" vs "known but rejected").
SupportedFileType? lookupFileType(String fileName) {
  final dotIndex = fileName.lastIndexOf('.');
  if (dotIndex == -1 || dotIndex == fileName.length - 1) return null;
  final ext = fileName.substring(dotIndex + 1).toLowerCase();
  return kSupportedFileTypes[ext];
}

bool isPrintable(String fileName) {
  final type = lookupFileType(fileName);
  return type != null && type.strategy != RenderStrategy.rejected;
}
