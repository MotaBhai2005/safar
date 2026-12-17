import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../money.dart';
import '../theme.dart';

/// Category colours for charts, from the validated categorical palette. Picked to match each
/// category's icon hue; the ring order in [chartCategories] keeps neighbouring colours apart
/// for colour-blind readers.
const categoryColors = {
  'travel': Color(0xFF257DE0),
  'food': Color(0xFFF47230),
  'tickets': Color(0xFF00B894),
  'stay': Color(0xFF6A4CE2),
  'shopping': Color(0xFFEE7FAC),
  'other': Color(0xFF8C95A3),
};

/// Your own categories: the first two get their own colours (checked against the six above,
/// in ring order); after that they share a light neutral and are told apart by name.
const _ownColors = [Color(0xFFA88A00), Color(0xFFB23A8E)];
const _ownMore = Color(0xFFB4BAC4);

Color categoryColor(String c, List<String> own) {
  final i = own.indexOf(c);
  return categoryColors[c] ?? (i >= 0 && i < _ownColors.length ? _ownColors[i] : _ownMore);
}
const _spentColor = Color(0xFF257DE0);
const _paceColor = Color(0xFF8C95A3);
const _grid = Color(0xFFE3E8F0);

String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Short axis labels: ₹900, ₹4.5k, ₹45k, ₹1.2L.
String compactRupees(int paise) {
  final r = paise / 100;
  String trim(double v) => v.toStringAsFixed(v < 10 ? 1 : 0).replaceAll(RegExp(r'\.0$'), '');
  if (r >= 100000) return '₹${trim(r / 100000)}L';
  if (r >= 1000) return '₹${trim(r / 1000)}k';
  return '₹${r.round()}';
}

/// Where the money went: a ring by category, with a ranked list that carries the exact
/// figures (the ring alone is hard to read by angle). Tap a slice or a row to pick it out.
class CategoryRing extends StatefulWidget {
  const CategoryRing(this.totals, {super.key, this.own = const []});
  final List<(String, int)> totals; // in categoryTotals order
  final List<String> own; // the traveller's categories, for their colours

  @override
  State<CategoryRing> createState() => _CategoryRingState();
}

class _CategoryRingState extends State<CategoryRing> {
  String? picked;

  @override
  Widget build(BuildContext context) {
    final total = widget.totals.fold(0, (s, t) => s + t.$2);
    final ranked = [...widget.totals]..sort((a, b) => b.$2.compareTo(a.$2));
    final focus = picked == null ? null : widget.totals.where((t) => t.$1 == picked).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 200,
        child: Stack(alignment: Alignment.center, children: [
          PieChart(
            PieChartData(
              sectionsSpace: 2, // a surface gap between slices
              centerSpaceRadius: 62,
              startDegreeOffset: -90,
              sections: [
                for (final (c, v) in widget.totals)
                  PieChartSectionData(
                    value: v.toDouble(),
                    color: categoryColor(c, widget.own),
                    radius: picked == c ? 34 : 28,
                    showTitle: false,
                  ),
              ],
              pieTouchData: PieTouchData(touchCallback: (event, r) {
                if (!event.isInterestedForInteractions || r?.touchedSection == null) return;
                final i = r!.touchedSection!.touchedSectionIndex;
                if (i < 0 || i >= widget.totals.length) return;
                setState(() => picked = widget.totals[i].$1);
              }),
            ),
          ),
          // The centre names whatever is picked, else the whole.
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(rupees(focus?.$2 ?? total), style: numerals(22)),
            Text(focus == null ? 'spent' : _cap(focus.$1),
                style: const TextStyle(color: C.muted, fontSize: 13)),
          ]),
        ]),
      ),
      const SizedBox(height: 8),
      for (final (c, v) in ranked)
        InkWell(
          onTap: () => setState(() => picked = picked == c ? null : c),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: categoryColor(c, widget.own), borderRadius: BorderRadius.circular(3)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(_cap(c),
                    style: TextStyle(fontWeight: picked == c ? FontWeight.w700 : FontWeight.w400)),
              ),
              SizedBox(
                width: 44,
                child: Text('${(v * 100 / total).round()}%',
                    softWrap: false, textAlign: TextAlign.end, style: const TextStyle(color: C.muted)),
              ),
              const SizedBox(width: 8),
              Text(rupees(v), softWrap: false, style: numerals(16)),
            ]),
          ),
        ),
    ]);
  }
}

/// Spending so far against an even budget pace, from before the trip to today.
/// Touch the chart to read any day.
class SpendLine extends StatelessWidget {
  const SpendLine(this.points, {super.key, required this.budget});
  final List<CurvePoint> points;
  final int budget;

  String _label(CurvePoint p) => p.day == null ? 'Before' : shortDate(p.day!);

  String _summary() {
    final last = points.last;
    if (points.length == 1) {
      return last.soFar == 0
          ? 'The line starts on the first day of the trip.'
          : '${rupees(last.soFar)} bought before the trip. The line continues from the first day.';
    }
    if (budget == 0) return '${rupees(last.soFar)} spent by ${_label(last)}.';
    final gap = last.soFar - last.pace;
    return gap > 0
        ? '${rupees(last.soFar)} spent by ${_label(last)}, ${rupees(gap)} ahead of the budget pace.'
        : '${rupees(last.soFar)} spent by ${_label(last)}, ${rupees(-gap)} under the budget pace.';
  }

  @override
  Widget build(BuildContext context) {
    final summary = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(_summary(), style: const TextStyle(color: C.ink)),
    );
    if (points.length == 1) return summary;

    final showPace = budget > 0;
    final top = [for (final p in points) showPace ? (p.soFar > p.pace ? p.soFar : p.pace) : p.soFar]
        .fold(1, (m, v) => v > m ? v : m);
    final maxY = top * 1.15;
    final step = ((points.length - 1) / 4).ceil().clamp(1, 1000); // about five x labels
    final spots = [for (var i = 0; i < points.length; i++) FlSpot(i.toDouble(), points[i].soFar.toDouble())];

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      summary,
      if (showPace)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(spacing: 16, runSpacing: 4, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 18, height: 2, color: _spentColor),
              const SizedBox(width: 6),
              const Text('Spent so far', style: TextStyle(fontSize: 13)),
            ]),
            const Row(mainAxisSize: MainAxisSize.min, children: [
              _Dashes(),
              SizedBox(width: 6),
              Text('Budget pace', style: TextStyle(fontSize: 13)),
            ]),
          ]),
        ),
      SizedBox(
        height: 200,
        child: LineChart(
          LineChartData(
            minX: 0,
            maxX: (points.length - 1).toDouble(),
            minY: 0,
            maxY: maxY,
            borderData: FlBorderData(show: false),
            gridData: FlGridData(
              drawVerticalLine: false,
              horizontalInterval: maxY / 4,
              getDrawingHorizontalLine: (_) => const FlLine(color: _grid, strokeWidth: 1),
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 48,
                  interval: maxY / 4,
                  getTitlesWidget: (v, meta) => v == 0 || v >= maxY
                      ? const SizedBox.shrink()
                      : SideTitleWidget(
                          meta: meta,
                          child: Text(compactRupees(v.round()),
                              softWrap: false, style: const TextStyle(color: C.muted, fontSize: 11)),
                        ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 24,
                  interval: 1,
                  getTitlesWidget: (v, meta) {
                    final i = v.round();
                    final edge = i == 0 || i == points.length - 1;
                    if (i < 0 || i >= points.length || (!edge && i % step != 0)) return const SizedBox.shrink();
                    return SideTitleWidget(
                      meta: meta,
                      child: Text(_label(points[i]), softWrap: false, style: const TextStyle(color: C.muted, fontSize: 11)),
                    );
                  },
                ),
              ),
            ),
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => C.ink,
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                maxContentWidth: 160,
                getTooltipItems: (touched) => [
                  for (final t in touched)
                    t.barIndex != 0
                        ? null
                        : () {
                            final p = points[t.x.round()];
                            return LineTooltipItem(
                              '${p.day == null ? 'Before the trip' : shortDate(p.day!)}\n',
                              const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                              textAlign: TextAlign.start,
                              children: [
                                TextSpan(
                                  text: [
                                    if (p.day != null) 'That day ${rupees(p.thatDay)}',
                                    'So far ${rupees(p.soFar)}',
                                    if (showPace) 'Pace ${rupees(p.pace)}',
                                  ].join('\n'),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w400),
                                ),
                              ],
                            );
                          }(),
                ],
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                color: _spentColor,
                barWidth: 2,
                isCurved: false,
                dotData: FlDotData(
                  show: points.length <= 12,
                  getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
                      radius: 4, color: _spentColor, strokeWidth: 2, strokeColor: C.background),
                ),
              ),
              if (showPace)
                LineChartBarData(
                  spots: [for (var i = 0; i < points.length; i++) FlSpot(i.toDouble(), points[i].pace.toDouble())],
                  color: _paceColor,
                  barWidth: 2,
                  dashArray: const [6, 4],
                  dotData: const FlDotData(show: false),
                ),
            ],
          ),
        ),
      ),
    ]);
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();
  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < 3; i++) ...[
          Container(width: 5, height: 2, color: _paceColor),
          if (i < 2) const SizedBox(width: 2),
        ],
      ]);
}
