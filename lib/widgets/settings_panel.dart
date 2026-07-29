import 'package:flutter/material.dart';
import '../models/print_settings.dart';
import 'neumorphic_ui.dart';

class SettingsPanel extends StatefulWidget {
  final PrintSettings settings;
  final ValueChanged<PrintSettings> onChanged;

  const SettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  bool _showMoreSettings = false;
  final _customRangeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _customRangeController.text = widget.settings.customPageRange;
  }

  void _update(PrintSettings Function(PrintSettings) mutate) {
    widget.onChanged(mutate(widget.settings));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Copies', style: TextStyle(fontWeight: FontWeight.bold)),
            Row(
              children: [
                _NeuIconButton(
                  icon: Icons.remove,
                  onTap: s.copies > 1 ? () => _update((s) => s.copyWith(copies: s.copies - 1)) : null,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('${s.copies}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
                _NeuIconButton(
                  icon: Icons.add,
                  onTap: () => _update((s) => s.copyWith(copies: s.copies + 1)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        _dropdownRow<PaperSize>('Paper size', s.paperSize, {
          PaperSize.a4: 'A4', PaperSize.letter: 'Letter', PaperSize.legal: 'Legal', PaperSize.a5: 'A5',
        }, (v) => _update((s) => s.copyWith(paperSize: v))),
        const SizedBox(height: 16),
        _segmentedRow<PageLayout>('Layout', s.layout, {
          PageLayout.portrait: 'Portrait', PageLayout.landscape: 'Landscape',
        }, (v) => _update((s) => s.copyWith(layout: v))),
        const SizedBox(height: 24),

        const Text('Pages', style: TextStyle(fontWeight: FontWeight.bold)),
        RadioGroup<PageRangeMode>(
          groupValue: s.pageRangeMode,
          onChanged: (v) { if (v != null) _update((s) => s.copyWith(pageRangeMode: v)); },
          child: Column(
            children: [
              RadioListTile<PageRangeMode>(contentPadding: EdgeInsets.zero, title: const Text('All'), value: PageRangeMode.all, fillColor: WidgetStateProperty.all(Palette.purpleDark)),
              RadioListTile<PageRangeMode>(contentPadding: EdgeInsets.zero, title: const Text('Odd pages only'), value: PageRangeMode.oddOnly, fillColor: WidgetStateProperty.all(Palette.purpleDark)),
              RadioListTile<PageRangeMode>(contentPadding: EdgeInsets.zero, title: const Text('Even pages only'), value: PageRangeMode.evenOnly, fillColor: WidgetStateProperty.all(Palette.purpleDark)),
              RadioListTile<PageRangeMode>(
                contentPadding: EdgeInsets.zero,
                title: TextField(
                  controller: _customRangeController,
                  enabled: s.pageRangeMode == PageRangeMode.custom,
                  decoration: const InputDecoration(hintText: 'e.g. 1-5, 8, 11-13', isDense: true, border: InputBorder.none),
                  onChanged: (v) => _update((s) => s.copyWith(customPageRange: v)),
                ),
                value: PageRangeMode.custom,
                fillColor: WidgetStateProperty.all(Palette.purpleDark),
              ),
            ],
          ),
        ),

        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Print on both sides', style: TextStyle(fontWeight: FontWeight.bold)),
            GestureDetector(
              onTap: () => _update((s) => s.copyWith(duplex: !s.duplex)),
              child: NeuContainer(
                pressed: s.duplex,
                color: s.duplex ? Palette.green : kNeuBackground,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(s.duplex ? 'On' : 'Off', style: TextStyle(color: s.duplex ? Palette.greenDark : Colors.grey, fontWeight: FontWeight.bold)),
              ),
            )
          ],
        ),

        const SizedBox(height: 16),
        GestureDetector(
          onTap: () => setState(() => _showMoreSettings = !_showMoreSettings),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(_showMoreSettings ? 'Fewer settings' : 'More settings', style: const TextStyle(color: Palette.purpleDark, fontWeight: FontWeight.bold)),
              const Icon(Icons.expand_more, color: Palette.purpleDark),
            ],
          ),
        ),

        if (_showMoreSettings) ...[
          const SizedBox(height: 16),
          _dropdownRow<ScaleMode>('Scale', s.scaleMode, {
            ScaleMode.fitToPrintableArea: 'Fit to area', ScaleMode.actualSize: 'Actual size', ScaleMode.customPercent: 'Custom %',
          }, (v) => _update((s) => s.copyWith(scaleMode: v))),
          _dropdownRow<int>('Pages per sheet', s.pagesPerSheet, {1: '1', 2: '2', 4: '4'}, (v) => _update((s) => s.copyWith(pagesPerSheet: v))),
          _dropdownRow<int>('Quality', s.dpi, {300: '300 dpi', 600: '600 dpi'}, (v) => _update((s) => s.copyWith(dpi: v))),
          _dropdownRow<String>('Margins', s.margins, {'default': 'Default', 'none': 'None', 'minimum': 'Minimum'}, (v) => _update((s) => s.copyWith(margins: v))),
        ],
      ],
    );
  }

  Widget _dropdownRow<T>(String label, T value, Map<T, String> items, ValueChanged<T> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          NeuContainer(
            pressed: true,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: DropdownButton<T>(
              value: value,
              underline: const SizedBox(),
              style: const TextStyle(color: Palette.purpleDark, fontWeight: FontWeight.bold),
              icon: const Icon(Icons.arrow_drop_down, color: Palette.purpleDark),
              items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) { if (v != null) onChanged(v); },
            ),
          ),
        ],
      ),
    );
  }

  Widget _segmentedRow<T extends Object>(String label, T value, Map<T, String> items, ValueChanged<T> onChanged) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label),
        NeuContainer(
          pressed: true,
          padding: const EdgeInsets.all(4),
          child: SegmentedButton<T>(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) return Palette.purple;
                return Colors.transparent;
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) return Palette.purpleDark;
                return Colors.grey;
              }),
              side: WidgetStateProperty.all(BorderSide.none),
              visualDensity: VisualDensity.compact,
            ),
            segments: [for (final e in items.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {value},
            onSelectionChanged: (set) => onChanged(set.first),
          ),
        ),
      ],
    );
  }
}

class _NeuIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _NeuIconButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: NeuContainer(
        padding: const EdgeInsets.all(8),
        child: Icon(icon, size: 16, color: onTap == null ? Colors.grey : Palette.purpleDark),
      ),
    );
  }
}