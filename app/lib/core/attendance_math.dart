class AttendanceCount {
  const AttendanceCount(this.attended, this.total)
    : assert(attended >= 0 && total >= attended);

  final int attended;
  final int total;
  int get missed => total - attended;
  double? get percentage => total == 0 ? null : 100 * attended / total;

  int? safeMisses(int targetBps) {
    _checkTarget(targetBps);
    if (total == 0 || attended * 10000 < total * targetBps) return null;
    return attended * 10000 ~/ targetBps - total;
  }

  int? recovery(int targetBps) {
    _checkTarget(targetBps);
    if (total == 0) return 0;
    final deficit = total * targetBps - attended * 10000;
    if (deficit <= 0) return 0;
    final gain = 10000 - targetBps;
    return gain == 0 ? null : (deficit + gain - 1) ~/ gain;
  }

  double projected(bool present) =>
      100 * (attended + (present ? 1 : 0)) / (total + 1);

  String standing(int targetBps) {
    if (total == 0) return 'No conducted classes';
    final safe = safeMisses(targetBps);
    if (safe == null) return 'Below minimum';
    return attended * 10000 == total * targetBps ? 'At minimum' : 'Safe';
  }

  void _checkTarget(int targetBps) {
    RangeError.checkValueInInterval(targetBps, 1, 10000);
  }
}

class LabComponentCount {
  const LabComponentCount(this.count, this.weight);
  final AttendanceCount count;
  final double weight;
}

double? labPercentage(List<LabComponentCount> components, String policy) {
  final recorded = components.where((item) => item.count.total > 0);
  if (recorded.isEmpty) return null;
  if (policy == 'by_session') {
    final total = recorded.fold(0, (sum, item) => sum + item.count.total);
    final attended = recorded.fold(0, (sum, item) => sum + item.count.attended);
    return 100 * attended / total;
  }
  final weighted = policy == 'weighted_components';
  double denominator = 0;
  double numerator = 0;
  for (final item in recorded) {
    final weight = weighted ? item.weight : 1.0;
    denominator += weight;
    numerator += item.count.percentage! * weight;
  }
  return numerator / denominator;
}
