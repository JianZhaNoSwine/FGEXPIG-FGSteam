/// 会员等级（与云端 351_commu_vip.member_level 一致）。
///
/// 经验值/等级系统已移除，本文件仅保留好友卡 vip 标所需的会员等级。
enum MemberLevel {
  normal('normal'),
  bronze('bronze'),
  silver('silver'),
  gold('gold');

  const MemberLevel(this.code);
  final String code;

  static MemberLevel fromCode(String? code) => MemberLevel.values.firstWhere(
    (m) => m.code == code,
    orElse: () => MemberLevel.normal,
  );

  bool get isGold => this == MemberLevel.gold;
}
