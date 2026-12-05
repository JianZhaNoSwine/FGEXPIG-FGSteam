/// 全 app 统一时间口径。
///
/// 数据库与服务端时间一律按 UTC+0 存储；业务日切换点是 UTC 20:00。
/// 例：UTC 11-30 20:00 起进入业务日 12-01，UTC 12-01 20:00 起进入 12-02。
/// app 内部只用业务日 key 做「今天 / 刷新 / 截止」判定，展示时统一换算到
/// Windows 系统所在时区（Dart 的 DateTime.toLocal() 读取系统时区）。
abstract final class AppTime {
  /// 业务日切换的 UTC 小时。
  static const int boundaryHourUtc = 20;

  static const Duration _oneDay = Duration(days: 1);

  /// 当前时刻所属业务日（UTC 日历日，00:00）。
  static DateTime businessDay([DateTime? at]) {
    final utc = (at ?? DateTime.now()).toUtc();
    final date = DateTime.utc(utc.year, utc.month, utc.day);
    return utc.hour >= boundaryHourUtc ? date.add(_oneDay) : date;
  }

  /// 业务日 key：yyyy-MM-dd（UTC 日期）。
  static String dayKey([DateTime? at]) => keyOf(businessDay(at));

  static String keyOf(DateTime day) {
    final d = day.toUtc();
    final month = d.month.toString().padLeft(2, '0');
    final date = d.day.toString().padLeft(2, '0');
    return '${d.year.toString().padLeft(4, '0')}-$month-$date';
  }

  static DateTime dayFromKey(String key) {
    final parts = key.trim().split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) return DateTime.utc(y, m, d);
    }
    return businessDay();
  }

  /// 业务日 D 的起始时刻，换算成 Windows 本地时区。
  /// 即 UTC (D-1) 20:00 对应的本地时间，例如 UTC+8 下为 D 日 04:00。
  static DateTime localStart(DateTime businessDay) {
    return DateTime.utc(
      businessDay.year,
      businessDay.month,
      businessDay.day,
    )
        .subtract(_oneDay)
        .add(Duration(hours: boundaryHourUtc))
        .toLocal();
  }

  /// 下一个业务日切换的本地时刻（用于倒计时）。
  static DateTime nextLocalStart([DateTime? at]) =>
      localStart(businessDay(at).add(_oneDay));

  /// 解析云端时间戳：无时区后缀按 UTC+0 处理，随后转本地时区。
  /// 纯日期串（yyyy-MM-dd）不是时间戳，交给 [parseBusinessDate]。
  static DateTime? parseCloudTime(String? text) {
    if (text == null) return null;
    var value = text.trim();
    if (value.isEmpty || value.length == 10) return null;
    final hasZone = value.endsWith('Z') ||
        RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(value);
    if (!hasZone) {
      value = value.replaceFirst(' ', 'T');
      value = '${value}Z';
    }
    return DateTime.tryParse(value)?.toLocal();
  }

  /// 解析纯业务日期（yyyy-MM-dd / yyyy/M/d / yyyy年M月d日）。
  /// 返回 UTC 日历日，不做时区换算；只用于业务日比较。
  static DateTime? parseBusinessDate(String? text) {
    if (text == null) return null;
    final match = RegExp(
      r'^(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})',
    ).firstMatch(text.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    return DateTime.utc(year, month, day);
  }
}
