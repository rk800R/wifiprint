# WiFi Printer

A Flutter Android app that sends files directly to an HP LaserJet 1320 printer connected to a router's USB port. No print server, no drivers, no cloud printing -- just raw PCL bytes over a TCP socket.

## How it works

The printer is plugged into a ZTE F670L (PTCL) router's USB port, which exposes it as a raw JetDirect printer on port 9100. The app opens a direct TCP socket to the router's IP address, encodes each file as PCL 5e (the page description language that HP LaserJet printers understand), and sends the bytes straight to the printer.

The pipeline for every file looks like this:

1. File is picked from the file picker or shared from another app
2. FileValidatorService checks if the format is supported (extension-based)
3. If accepted, the file is added to the print queue as a QueuedFile
4. When the user taps Print, PrintJobOrchestrator runs the queue
5. RasterizerService converts the file into a list of page bitmaps
6. PageFittingService resizes each bitmap to match the paper size at the chosen DPI
7. PclEncoderService encodes the bitmaps into PCL 5e byte stream
8. PrinterSocketService sends the bytes over a raw TCP socket to the printer

## Supported file formats

The app supports three categories of files:

**Direct raster (decoded straight to pixels):**
PNG, JPEG, BMP, GIF, WebP, TIFF

**Widget-tree render (built as a Flutter widget, then rasterized):**
PDF, SVG, Markdown, CSV, plain text, code files (.txt, .log, .json, .dart, .py, .js, .xml, .yaml)

**Rejected (no faithful on-device renderer exists):**
DOCX, DOC, PPTX, PPT, XLSX, XLS, EPUB, HTML

The product principle is simple: better not to print than to print wrong. If a format cannot be rendered faithfully on the phone, the app refuses to print it and tells you why.

## Features

![Home screen](Screenshots/home.jpeg)

- Pick single or multiple files from the file picker, share/Open With from any app, or type a **Quick Note**
- Horizontally swipeable print queue with **real page previews**, page counts, and live per-file progress bars
- Interactive **Full Print Preview** modal with pinch-to-zoom and **Laser B&W Preview** toggle
- Global print settings: copies, paper size, portrait/landscape, page range (All / Odd / Even / Custom with live validation), duplex (off by default, Long-edge / Short-edge), custom scale %, **real 1/2/4 pages-per-sheet (N-up)**, DPI (600 native / 300 fast), Print tone (Floyd-Steinberg Dither / Crisp Text), and margins
- **Auto-Find Printer on Wi-Fi** LAN scanner, live **Test Connection** diagnostics, **Saved Printer Profiles**, **Print Test Page**, and **Recent Print History** with 1-tap reprint
- Fast **PCL 5e TIFF PackBits (Mode 2)** compression + blank-row skipping encoded in background isolates
- One file failing never stops the rest of the batch, with 1-tap **Retry failed** and live **Cancel**
- Neumorphic pastel UI design

## Getting started

### Prerequisites

- Flutter SDK (3.3.0 or higher)
- Android device or emulator

### Installation

1. Clone the repository
2. Run `flutter pub get` to install dependencies
3. Connect your Android device or start an emulator
4. Run `flutter run` to build and install the app

### Configuration

![Printer settings screen](Screenshots/printer_setup.jpeg)

The app defaults to connecting to `192.168.1.1:9100`. If your printer is on a different IP address or port, open the settings screen from the home screen and update the values. The settings are saved and persist between app restarts.

## Architecture

The code is organized into four main directories under `lib/`:

**models/** -- Data classes that represent the core concepts:
- PrintSettings: all the print options (copies, paper size, layout, page range, duplex, scale, DPI, margins)
- QueuedFile: one entry in the print queue with its status and rendered page paths
- FileType: the single source of truth for which file formats are supported and how they should be rendered

**services/** -- The business logic layer:
- FileValidatorService: checks if a file's extension is supported
- RasterizerService: converts files into page bitmaps (dispatches to the right renderer based on file type)
- PageFittingService: resizes bitmaps to match the target paper size and DPI
- PclEncoderService: encodes bitmaps into PCL 5e byte stream with Floyd-Steinberg dithering
- PrinterSocketService: sends PCL bytes over a raw TCP socket with detailed error reporting
- PrintJobOrchestrator: ties the whole pipeline together with per-file progress callbacks
- PrinterSettingsService: persists printer IP and port to SharedPreferences

**screens/** -- The UI screens:
- HomeScreen: the landing page with file picker and printer status indicator
- PrintQueueScreen: the horizontally swipeable queue with settings panel and print button
- PrinterSettingsScreen: IP address and port configuration

**widgets/** -- Reusable UI components:
- NeumorphicUI: the neumorphic design system (NeuContainer, NeuButton, NeuTextField, Palette)
- SettingsPanel: the print settings form (copies, paper size, layout, page range, duplex, more settings)

  ![Page configuration settings](Screenshots/page%20config%201.jpeg)

- QueuedFileCard: one card in the print queue carousel with status and preview

  ![Additional page settings](Screenshots/page%20config%202.jpeg)

**utils/** -- Utility helpers:
- OffscreenRenderHelper: GPU-safe offscreen widget renderer with print theme & automatic height tiling
- PageRangeParser: single source of truth for page-range parsing, live syntax validation, and sheet estimation

## Testing

Run static analysis and the unit/widget test suite:

```bash
flutter analyze
flutter test
```
