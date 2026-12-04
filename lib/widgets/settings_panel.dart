import 'package:flutter/material.dart';
import '../models/print_settings.dart';
import '../utils/page_range_parser.dart';
import 'neumorphic_ui.dart';

class SettingsPanel extends StatefulWidget {
  final PrintSettings settings;
  final ValueChanged<PrintSettings> onChanged;
  final VoidCallback? onSaveDefaults;
  final bool isLocked;

  const SettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
    this.onSaveDefaults,
    this.isLocked = false,
  });

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  bool _showMoreSettings = false;
  late final TextEditingController _customRangeController;

  @override
  void initState() {
    super.initState();
    _customRangeController =
        TextEditingController(text: widget.settings.customPageRange);
  }

  @override
  void didUpdateWidget(covariant SettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.settings.customPageRange != _customRangeController.text &&
        widget.settings.customPageRange != oldWidget.settings.customPageRange) {
      _customRangeController.text = widget.settings.customPageRange;
    }
  }

  @override
  void dispose() {
    _customRangeController.dispose();
    super.dispose();
  }

  void _update(PrintSettings Function(PrintSettings) mutate) {
    if (widget.isLocked) return;
    widget.onChanged(mutate(widget.settings));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final customRangeError = s.pageRangeMode == PageRangeMode.custom &&
            s.customPageRange.trim().isNotEmpty
        ? PageRangeParser.validateCustomRangeSyntax(s.customPageRange)
        : null;

    return IgnorePointer(
      ignoring: widget.isLocked,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: widget.isLocked ? 0.6 : 1.0,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          children: [
            // --- Copies ---
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Copies',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Palette.ink,
                  ),
                ),
                Row(
                  children: [
                    _NeuIconButton(
                      icon: Icons.remove,
                      onTap: s.copies > 1
                          ? () => _update((s) => s.copyWith(copies: s.copies - 1))
                          : null,
                    ),
                    SizedBox(
                      width: 44,
                      child: Center(
                        child: Text(
                          '${s.copies}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: Palette.ink,
                          ),
                        ),
                      ),
                    ),
                    _NeuIconButton(
                      icon: Icons.add,
                      onTap: s.copies < 99
                          ? () => _update((s) => s.copyWith(copies: s.copies + 1))
                          : null,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),

            // --- Paper size ---
            _dropdownRow<PaperSize>(
              'Paper size',
              s.paperSize,
              const {
                PaperSize.a4: 'A4',
                PaperSize.letter: 'Letter',
                PaperSize.legal: 'Legal',
                PaperSize.a5: 'A5',
              },
              (v) => _update((s) => s.copyWith(paperSize: v)),
            ),
            const SizedBox(height: 10),

            // --- Orientation ---
            _segmentedRow<PageLayout>(
              'Layout',
              s.layout,
              const {
                PageLayout.portrait: 'Portrait',
                PageLayout.landscape: 'Landscape',
              },
              (v) => _update((s) => s.copyWith(layout: v)),
            ),
            const SizedBox(height: 16),

            // --- Pages (compact 4-option chip bar) ---
            const Text(
              'Pages',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Palette.ink,
              ),
            ),
            const SizedBox(height: 8),
            NeuContainer(
              pressed: true,
              padding: const EdgeInsets.all(4),
              borderRadius: 14,
              child: Row(
                children: [
                  for (final entry in const {
                    PageRangeMode.all: 'All',
                    PageRangeMode.oddOnly: 'Odd',
                    PageRangeMode.evenOnly: 'Even',
                    PageRangeMode.custom: 'Custom',
                  }.entries)
                    Expanded(
                      child: GestureDetector(
                        onTap: () =>
                            _update((s) => s.copyWith(pageRangeMode: entry.key)),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 130),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: s.pageRangeMode == entry.key
                                ? Palette.purple
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              entry.value,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: s.pageRangeMode == entry.key
                                    ? Palette.purpleDark
                                    : Palette.inkMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            if (s.pageRangeMode == PageRangeMode.custom) ...[
              const SizedBox(height: 10),
              NeuTextField(
                controller: _customRangeController,
                hintText: 'e.g. 1-3, 5, 8-10',
                prefixIcon: const Icon(
                  Icons.filter_list,
                  size: 18,
                  color: Palette.purpleDark,
                ),
                keyboardType: TextInputType.text,
                autocorrect: false,
                onChanged: (v) =>
                    _update((s) => s.copyWith(customPageRange: v)),
              ),
              if (customRangeError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 6),
                  child: Text(
                    customRangeError,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Palette.pinkDark,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],

            const SizedBox(height: 16),

            // --- Duplex (defaults OFF per locked product decision) ---
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Print on both sides',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Palette.ink,
                      ),
                    ),
                    Text(
                      'Automatic hardware duplex',
                      style: TextStyle(fontSize: 11.5, color: Palette.inkMuted),
                    ),
                  ],
                ),
                GestureDetector(
                  onTap: () => _update((s) => s.copyWith(duplex: !s.duplex)),
                  child: NeuContainer(
                    pressed: s.duplex,
                    color: s.duplex ? Palette.green : kNeuBackground,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 9,
                    ),
                    borderRadius: 14,
                    child: Text(
                      s.duplex ? 'On' : 'Off',
                      style: TextStyle(
                        color: s.duplex ? Palette.greenDark : Palette.inkMuted,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),

            if (s.duplex) ...[
              const SizedBox(height: 12),
              _segmentedRow<DuplexBinding>(
                'Flip edge',
                s.duplexBinding,
                const {
                  DuplexBinding.longEdge: 'Long edge',
                  DuplexBinding.shortEdge: 'Short edge',
                },
                (v) => _update((s) => s.copyWith(duplexBinding: v)),
              ),
            ],

            const SizedBox(height: 16),

            // --- Expandable More Settings ---
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  setState(() => _showMoreSettings = !_showMoreSettings),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _showMoreSettings ? 'Fewer settings' : 'More settings',
                      style: const TextStyle(
                        color: Palette.purpleDark,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _showMoreSettings
                          ? Icons.expand_less
                          : Icons.expand_more,
                      color: Palette.purpleDark,
                    ),
                  ],
                ),
              ),
            ),

            if (_showMoreSettings) ...[
              const SizedBox(height: 10),
              _dropdownRow<ScaleMode>(
                'Scale',
                s.scaleMode,
                const {
                  ScaleMode.fitToPrintableArea: 'Fit to page (No crop)',
                  ScaleMode.fillPage: 'Fill page',
                  ScaleMode.actualSize: 'Actual size',
                  ScaleMode.customPercent: 'Custom %',
                },
                (v) => _update((s) => s.copyWith(scaleMode: v)),
              ),

              if (s.scaleMode == ScaleMode.customPercent) ...[
                const SizedBox(height: 6),
                NeuContainer(
                  pressed: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      const Text(
                        'Zoom',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Palette.inkMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: s.customScalePercent.clamp(25, 200).toDouble(),
                          min: 25,
                          max: 200,
                          divisions: 35,
                          activeColor: Palette.purpleDark,
                          onChanged: (v) => _update(
                            (s) => s.copyWith(customScalePercent: v.round()),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${s.customScalePercent}%',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Palette.purpleDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
              ],

              _segmentedRow<int>(
                'Pages per sheet',
                s.pagesPerSheet,
                const {1: '1', 2: '2', 4: '4'},
                (v) => _update((s) => s.copyWith(pagesPerSheet: v)),
              ),
              const SizedBox(height: 8),

              _dropdownRow<int>(
                'Quality',
                s.dpi,
                const {600: '600 dpi (Native)', 300: '300 dpi (Fast)'},
                (v) => _update((s) => s.copyWith(dpi: v)),
              ),

              _dropdownRow<HalftoneMode>(
                'Print tone',
                s.halftoneMode,
                const {
                  HalftoneMode.dithered: 'Photo / Auto (Dither)',
                  HalftoneMode.crispText: 'Crisp Text',
                },
                (v) => _update((s) => s.copyWith(halftoneMode: v)),
              ),

              _dropdownRow<String>(
                'Margins',
                s.margins,
                const {
                  'default': 'Default (0.5")',
                  'minimum': 'Narrow (0.25")',
                  'none': 'Edge-to-edge (Printable)',
                },
                (v) => _update((s) => s.copyWith(margins: v)),
              ),

              if (widget.onSaveDefaults != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: widget.onSaveDefaults,
                    icon: const Icon(
                      Icons.bookmark_outline,
                      size: 16,
                      color: Palette.purpleDark,
                    ),
                    label: const Text(
                      'Save as my defaults',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Palette.purpleDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _dropdownRow<T>(
    String label,
    T value,
    Map<T, String> items,
    ValueChanged<T> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(color: Palette.ink, fontWeight: FontWeight.w500),
          ),
          NeuContainer(
            pressed: true,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            borderRadius: 12,
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              underline: const SizedBox(),
              dropdownColor: kNeuBackground,
              style: const TextStyle(
                color: Palette.purpleDark,
                fontWeight: FontWeight.bold,
                fontSize: 13.5,
              ),
              icon: const Icon(
                Icons.arrow_drop_down,
                color: Palette.purpleDark,
              ),
              items: [
                for (final e in items.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _segmentedRow<T extends Object>(
    String label,
    T value,
    Map<T, String> items,
    ValueChanged<T> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(color: Palette.ink, fontWeight: FontWeight.w500),
          ),
          NeuContainer(
            pressed: true,
            padding: const EdgeInsets.all(4),
            borderRadius: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in items.entries)
                  GestureDetector(
                    onTap: () => onChanged(e.key),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: value == e.key
                            ? Palette.purple
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        e.value,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: value == e.key
                              ? Palette.purpleDark
                              : Palette.inkMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NeuIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _NeuIconButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return NeuButton(
      onPressed: onTap,
      padding: const EdgeInsets.all(9),
      borderRadius: 12,
      child: Icon(
        icon,
        size: 16,
        color: onTap == null ? Colors.grey : Palette.purpleDark,
      ),
    );
  }
}
