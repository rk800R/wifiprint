# WiFi Printer App — Build Brief for Implementing Agent

## What this app does
Sends files directly from an Android phone to an HP LaserJet 1320 that's
physically plugged into a router's USB port. The router (ZTE F670L /
PTCL) exposes it as a raw JetDirect printer on `192.168.1.1:9100` —
confirmed reachable via a TCP socket test. No print server, no drivers,
no cloud printing service — just raw PCL bytes over a socket.

## Locked product decisions (do not silently change these)
1. **Settings are global to the whole batch**, not per-file.
2. **Unsupported files are rejected immediately and never added to the
   queue** — no partial adds, no silent skipping. Rejection message
   must name the file and say why (see `file_validator_service.dart`).
3. **DOCX, PPTX, XLS(X), legacy DOC/PPT, EPUB, and HTML are permanently
   rejected** — there is no Dart-native renderer that can reproduce
   these formats faithfully, and the product principle is "better not
   to print than to print wrong." Do not add partial/plain-text
   fallback rendering for these without discussing it — it was
   explicitly rejected earlier in scoping.
4. **Duplex ("print on both sides") defaults to OFF** even though the
   1320 supports duplex hardware-side.
5. **Quality defaults to 600 dpi** (native resolution of the 1320).
6. File type validation is **extension-based only** — no magic-byte
   sniffing for v1.
7. The app must register for **both** the Share sheet (`ACTION_SEND` /
   `ACTION_SEND_MULTIPLE`) and **"Open with"** (`ACTION_VIEW`) — see
   `android_manifest_snippet/`.
8. On a batch print job, **one file failing does not stop the rest of
   the batch** — see `PrintJobOrchestrator.runQueue`.

## Pipeline (how a file becomes a printed page)
```
File picked/shared
   -> FileValidatorService.validate()      [accept or reject, extension-based]
   -> QueuedFile added to carousel
   -> (on "Print" tapped) PrintJobOrchestrator.runQueue()
        -> RasterizerService.rasterize()   [file bytes -> List<img.Image> pages]
        -> PclEncoderService.encodeDocument() [bitmaps + settings -> raw PCL bytes]
        -> PrinterSocketService.sendPrintJob() [raw TCP socket -> 192.168.1.1:9100]
```

## Supported formats and their render strategy
See `lib/models/file_type.dart` — this is the SINGLE SOURCE OF TRUTH.
Every other file (validator, rasterizer, UI icons) should read from this
map rather than hardcoding its own extension list.

- **Direct raster** (decode bytes -> pixels, `package:image`): PNG, JPEG,
  BMP, GIF, WEBP, TIFF.
- **Widget-tree render, then rasterize**: PDF (via `pdfx`), SVG (via
  `flutter_svg`), Markdown (via `flutter_markdown`), CSV (via
  `package:csv` + a Table widget), plain text/code files (`.txt`, `.log`,
  `.json`, `.dart`, `.py`, `.js`, `.xml`, `.yaml`).
- **Rejected, no exceptions**: DOCX, DOC, PPTX, PPT, XLSX, XLS, EPUB,
  HTML/HTM.

## What's genuinely implemented vs. what's a stub
**Implemented (real logic, should work or need only minor fixes):**
- `file_validator_service.dart` — full validation + rejection messaging.
- `pcl_encoder_service.dart` — real PCL 5e escape sequences, page range
  parsing, 1-bit monochrome raster encoding. Uncompressed raster mode
  (mode 0) — works but produces large payloads; RLE compression (mode 2)
  is a good follow-up optimization, not a blocker.
- `printer_socket_service.dart` — full socket lifecycle, distinguishes
  connection-refused vs. timeout vs. unreachable vs. mid-stream failure,
  with user-facing messages for each.
- `print_job_orchestrator.dart` — ties the whole pipeline together with
  per-file progress callbacks.
- Direct-raster image decoding in `rasterizer_service.dart`.
- PDF rasterization in `rasterizer_service.dart` (via `pdfx`).
- All UI screens/widgets (`home_screen.dart`, `print_queue_screen.dart`,
  `settings_panel.dart`, `queued_file_card.dart`) — functional Flutter,
  should run as-is modulo the stubs below.

**Stubbed — marked `AGENT TODO` in code, needs real implementation:**
- SVG rasterization (`_rasterizeSvg`) — outline given, needs the exact
  `flutter_svg`/`vector_graphics` API for the pinned package version.
- Markdown rasterization (`_rasterizeMarkdown`) — needs
  `OffscreenRenderHelper` wired up + pagination via
  `sliceTallBitmapIntoPages`.
- CSV rasterization (`_rasterizeCsv`) — same pattern as Markdown, render
  as a `Table`/`DataTable` widget first.
- Plain text/code rasterization (`_rasterizePlainText`) — paginate by
  line count (not pixel-slicing) to avoid cutting a text line in half at
  a page boundary.
- `OffscreenRenderHelper` itself — the RenderRepaintBoundary/PipelineOwner
  approach is correct in spirit but should be tested against the exact
  Flutter SDK version in use; the API has had minor churn across
  versions.
- Share-sheet intent handling in Dart (`share_handler` package) — needs
  to be wired into `main.dart` to catch incoming shares and route
  directly to `PrintQueueScreen`, bypassing `HomeScreen`.
- Preview thumbnails in `queued_file_card.dart` currently show a generic
  icon instead of the actual rendered page — swap in
  `Image.file(renderedPagePaths.first)` once rasterization writes PNG
  previews to disk.
- Printer IP/port is hardcoded in `printer_socket_service.dart` — fine
  for this specific router, but should eventually move to a settings
  screen if the app needs to support other printers/routers.

## Testing priority order
1. Direct-raster images (PNG/JPEG) — simplest end-to-end path, prove the
   socket + PCL encoding works before touching anything else.
2. PDF — second-simplest, exercises multi-page + `pdfx`.
3. Plain text — exercises the offscreen-render + pagination path.
4. Markdown, CSV, SVG — same pagination machinery, different content
   sources.

Do not spend time on formats 3–4 above until 1–2 are printing correctly
on the actual HP LaserJet 1320 — that de-risks the two riskiest
unknowns (raw PCL correctness, socket reliability) before adding
rendering complexity on top.
