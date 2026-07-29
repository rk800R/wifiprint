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

- Pick files from the file picker or share them into the app from any other app
- Horizontally swipeable print queue with per-file status indicators
- Global print settings (copies, paper size, layout, page range, duplex, scale, DPI, margins)
- Printer reachability check before starting a batch
- Per-file progress updates (rasterizing, encoding, sending, done, failed)
- One file failing does not stop the rest of the batch
- Printer IP and port are configurable and saved between sessions
- Neumorphic UI design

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
- OffscreenRenderHelper: renders a Flutter widget tree to a bitmap without showing it on screen (used for Markdown, CSV, and plain text rendering)

## Development notes

### Stubbed implementations

Some renderers are marked with AGENT TODO comments in the code and need real implementation:

- SVG rasterization needs the flutter_svg API wired up
- Markdown rasterization needs OffscreenRenderHelper wired up with pagination
- CSV rasterization needs the csv package parser wired up with a Table widget
- Plain text rasterization needs line-count-based pagination
- OffscreenRenderHelper itself should be tested against the exact Flutter SDK version

### Testing priority

1. Direct-raster images (PNG, JPEG) -- simplest end-to-end path
2. PDF -- second-simplest, exercises multi-page and pdfx
