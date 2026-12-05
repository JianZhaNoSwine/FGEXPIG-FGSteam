/// 猪石充值档位与金额计算：
/// - 固定档位给出「元数 → 猪石」及对应加成百分比；
/// - 自定义金额用完全背包求最优惠组合（档位可重复使用，1 元保底 100 猪石）；
/// - 优惠码在充值场景反向生效：商品付款减 p%，充值猪石加 p‰（即 ×0.1）。
library;

/// 单个充值档位。
class CurrencyPackage {
  const CurrencyPackage(this.yuan, this.stone, this.bonusPercent);

  final int yuan;
  final int stone;
  final int bonusPercent;
}

abstract final class CurrencyPackages {
  /// 七个固定档位：金额、到手猪石、加成百分比。
  static const List<CurrencyPackage> tiers = <CurrencyPackage>[
    CurrencyPackage(6, 648, 8),
    CurrencyPackage(30, 3330, 11),
    CurrencyPackage(68, 7888, 16),
    CurrencyPackage(128, 16000, 25),
    CurrencyPackage(198, 26334, 33),
    CurrencyPackage(328, 47888, 46),
    CurrencyPackage(648, 100440, 55),
  ];

  /// 自定义金额的最优惠猪石：完全背包，档位可重复，剩余按 1 元 = 100 猪石。
  /// 例：37 → 30 + 6 + 1 = 3330 + 648 + 100 = 4078。
  static int bestStone(int yuan) {
    if (yuan <= 0) return 0;
    // dp[i] = i 元能获得的最大猪石。
    final dp = List<int>.filled(yuan + 1, 0);
    for (var i = 1; i <= yuan; i++) {
      // 保底：这一元按原价 100 猪石计。
      var best = dp[i - 1] + 100;
      for (final tier in tiers) {
        if (i < tier.yuan) continue;
        final candidate = dp[i - tier.yuan] + tier.stone;
        if (candidate > best) best = candidate;
      }
      dp[i] = best;
    }
    return dp[yuan];
  }

  /// 把最优惠组合拆成档位计数，供文案/校验使用（从大到小贪心，经 dp 校验最优值）。
  static Map<int, int> bestCombination(int yuan) {
    final result = <int, int>{};
    if (yuan <= 0) return result;
    final best = List<int>.filled(yuan + 1, 0);
    final choice = List<int>.filled(yuan + 1, 0);
    for (var i = 1; i <= yuan; i++) {
      var value = best[i - 1] + 100;
      var picked = 0; // 0 表示按原价这一元。
      for (final tier in tiers) {
        if (i < tier.yuan) continue;
        final candidate = best[i - tier.yuan] + tier.stone;
        if (candidate > value) {
          value = candidate;
          picked = tier.yuan;
        }
      }
      best[i] = value;
      choice[i] = picked;
    }
    var left = yuan;
    while (left > 0) {
      final picked = choice[left];
      if (picked == 0) {
        result[0] = (result[0] ?? 0) + 1;
        left -= 1;
      } else {
        result[picked] = (result[picked] ?? 0) + 1;
        left -= picked;
      }
    }
    return result;
  }

  /// 优惠码反向加成：商品付款减 p%，充值猪石加 p‰。
  /// 传空表示未使用优惠码。返回加成后的猪石（四舍五入）。
  static int withCoupon(int stone, int? couponPercent) {
    if (couponPercent == null || couponPercent <= 0) return stone;
    return (stone * (1000 + couponPercent) / 1000).round();
  }
}
