import '../theme/fg_ui.dart';

import '../theme/paged_text_list.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_version.dart';
import 'changelog_store.dart';

/// 元素英文名（索引 = 原子序数 - 1），用于生成版本名 FGSteam V4 `Name`。
const List<String> _elementNames = [
  'Hydrogen',
  'Helium',
  'Lithium',
  'Beryllium',
  'Boron',
  'Carbon',
  'Nitrogen',
  'Oxygen',
  'Fluorine',
  'Neon',
  'Sodium',
  'Magnesium',
  'Aluminium',
  'Silicon',
  'Phosphorus',
  'Sulfur',
  'Chlorine',
  'Argon',
  'Potassium',
  'Calcium',
  'Scandium',
  'Titanium',
  'Vanadium',
  'Chromium',
  'Manganese',
  'Iron',
  'Cobalt',
  'Nickel',
  'Copper',
  'Zinc',
  'Gallium',
  'Germanium',
  'Arsenic',
  'Selenium',
  'Bromine',
  'Krypton',
  'Rubidium',
  'Strontium',
  'Yttrium',
  'Zirconium',
  'Niobium',
  'Molybdenum',
  'Technetium',
  'Ruthenium',
  'Rhodium',
  'Palladium',
  'Silver',
  'Cadmium',
  'Indium',
  'Tin',
  'Antimony',
  'Tellurium',
  'Iodine',
  'Xenon',
  'Caesium',
  'Barium',
  'Lanthanum',
  'Cerium',
  'Praseodymium',
  'Neodymium',
  'Promethium',
  'Samarium',
  'Europium',
  'Gadolinium',
  'Terbium',
  'Dysprosium',
  'Holmium',
  'Erbium',
  'Thulium',
  'Ytterbium',
  'Lutetium',
  'Hafnium',
  'Tantalum',
  'Tungsten',
  'Rhenium',
  'Osmium',
  'Iridium',
  'Platinum',
  'Gold',
  'Mercury',
  'Thallium',
  'Lead',
  'Bismuth',
  'Polonium',
  'Astatine',
  'Radon',
  'Francium',
  'Radium',
  'Actinium',
  'Thorium',
  'Protactinium',
  'Uranium',
  'Neptunium',
  'Plutonium',
  'Americium',
  'Curium',
  'Berkelium',
  'Californium',
  'Einsteinium',
  'Fermium',
  'Mendelevium',
  'Nobelium',
  'Lawrencium',
  'Rutherfordium',
  'Dubnium',
  'Seaborgium',
  'Bohrium',
  'Hassium',
  'Meitnerium',
  'Darmstadtium',
  'Roentgenium',
  'Copernicium',
  'Nihonium',
  'Flerovium',
  'Moscovium',
  'Livermorium',
  'Tennessine',
  'Oganesson',
];

/// 元素周期表中的一个格子。row/col 为标准周期表坐标（0 起）。
class _Element {
  const _Element(this.number, this.symbol, this.row, this.col);

  final int number;
  final String symbol;
  final int row;
  final int col;
}

/// 完整 118 元素周期表数据。第 N 号元素对应版本代号 4.NNN。
const List<_Element> _elements = [
  // 周期 1
  _Element(1, 'H', 0, 0), _Element(2, 'He', 0, 17),
  // 周期 2
  _Element(3, 'Li', 1, 0), _Element(4, 'Be', 1, 1),
  _Element(5, 'B', 1, 12), _Element(6, 'C', 1, 13),
  _Element(7, 'N', 1, 14), _Element(8, 'O', 1, 15),
  _Element(9, 'F', 1, 16), _Element(10, 'Ne', 1, 17),
  // 周期 3
  _Element(11, 'Na', 2, 0), _Element(12, 'Mg', 2, 1),
  _Element(13, 'Al', 2, 12), _Element(14, 'Si', 2, 13),
  _Element(15, 'P', 2, 14), _Element(16, 'S', 2, 15),
  _Element(17, 'Cl', 2, 16), _Element(18, 'Ar', 2, 17),
  // 周期 4
  _Element(19, 'K', 3, 0), _Element(20, 'Ca', 3, 1),
  _Element(21, 'Sc', 3, 2), _Element(22, 'Ti', 3, 3),
  _Element(23, 'V', 3, 4), _Element(24, 'Cr', 3, 5),
  _Element(25, 'Mn', 3, 6), _Element(26, 'Fe', 3, 7),
  _Element(27, 'Co', 3, 8), _Element(28, 'Ni', 3, 9),
  _Element(29, 'Cu', 3, 10), _Element(30, 'Zn', 3, 11),
  _Element(31, 'Ga', 3, 12), _Element(32, 'Ge', 3, 13),
  _Element(33, 'As', 3, 14), _Element(34, 'Se', 3, 15),
  _Element(35, 'Br', 3, 16), _Element(36, 'Kr', 3, 17),
  // 周期 5
  _Element(37, 'Rb', 4, 0), _Element(38, 'Sr', 4, 1),
  _Element(39, 'Y', 4, 2), _Element(40, 'Zr', 4, 3),
  _Element(41, 'Nb', 4, 4), _Element(42, 'Mo', 4, 5),
  _Element(43, 'Tc', 4, 6), _Element(44, 'Ru', 4, 7),
  _Element(45, 'Rh', 4, 8), _Element(46, 'Pd', 4, 9),
  _Element(47, 'Ag', 4, 10), _Element(48, 'Cd', 4, 11),
  _Element(49, 'In', 4, 12), _Element(50, 'Sn', 4, 13),
  _Element(51, 'Sb', 4, 14), _Element(52, 'Te', 4, 15),
  _Element(53, 'I', 4, 16), _Element(54, 'Xe', 4, 17),
  // 周期 6（57-71 镧系在下方单独行）
  _Element(55, 'Cs', 5, 0), _Element(56, 'Ba', 5, 1),
  _Element(72, 'Hf', 5, 3), _Element(73, 'Ta', 5, 4),
  _Element(74, 'W', 5, 5), _Element(75, 'Re', 5, 6),
  _Element(76, 'Os', 5, 7), _Element(77, 'Ir', 5, 8),
  _Element(78, 'Pt', 5, 9), _Element(79, 'Au', 5, 10),
  _Element(80, 'Hg', 5, 11), _Element(81, 'Tl', 5, 12),
  _Element(82, 'Pb', 5, 13), _Element(83, 'Bi', 5, 14),
  _Element(84, 'Po', 5, 15), _Element(85, 'At', 5, 16),
  _Element(86, 'Rn', 5, 17),
  // 周期 7（89-103 锕系在下方单独行）
  _Element(87, 'Fr', 6, 0), _Element(88, 'Ra', 6, 1),
  _Element(104, 'Rf', 6, 3), _Element(105, 'Db', 6, 4),
  _Element(106, 'Sg', 6, 5), _Element(107, 'Bh', 6, 6),
  _Element(108, 'Hs', 6, 7), _Element(109, 'Mt', 6, 8),
  _Element(110, 'Ds', 6, 9), _Element(111, 'Rg', 6, 10),
  _Element(112, 'Cn', 6, 11), _Element(113, 'Nh', 6, 12),
  _Element(114, 'Fl', 6, 13), _Element(115, 'Mc', 6, 14),
  _Element(116, 'Lv', 6, 15), _Element(117, 'Ts', 6, 16),
  _Element(118, 'Og', 6, 17),
  // 镧系 57-71
  _Element(57, 'La', 8, 2), _Element(58, 'Ce', 8, 3),
  _Element(59, 'Pr', 8, 4), _Element(60, 'Nd', 8, 5),
  _Element(61, 'Pm', 8, 6), _Element(62, 'Sm', 8, 7),
  _Element(63, 'Eu', 8, 8), _Element(64, 'Gd', 8, 9),
  _Element(65, 'Tb', 8, 10), _Element(66, 'Dy', 8, 11),
  _Element(67, 'Ho', 8, 12), _Element(68, 'Er', 8, 13),
  _Element(69, 'Tm', 8, 14), _Element(70, 'Yb', 8, 15),
  _Element(71, 'Lu', 8, 16),
  // 锕系 89-103
  _Element(89, 'Ac', 9, 2), _Element(90, 'Th', 9, 3),
  _Element(91, 'Pa', 9, 4), _Element(92, 'U', 9, 5),
  _Element(93, 'Np', 9, 6), _Element(94, 'Pu', 9, 7),
  _Element(95, 'Am', 9, 8), _Element(96, 'Cm', 9, 9),
  _Element(97, 'Bk', 9, 10), _Element(98, 'Cf', 9, 11),
  _Element(99, 'Es', 9, 12), _Element(100, 'Fm', 9, 13),
  _Element(101, 'Md', 9, 14), _Element(102, 'No', 9, 15),
  _Element(103, 'Lr', 9, 16),
];

/// 更新日志页的元素周期表：可点击每个已分配功能的格子，选中（含默认）变粉色。
/// 每个元素对应一个功能块，当前版本为氪（36），默认选中。
const Set<int> _assignedElements = {
  1,
  2,
  5,
  6,
  8,
  9,
  10,
  12,
  13,
  14,
  16,
  17,
  18,
  19,
  20,
  21,
  25,
  29,
  31,
  32,
  34,
  35,
  36,
  39,
  45,
  46,
  47,
  49,
  50,
  51,
  53,
  54,
  55,
  58,
  63,
  64,
  74,
  76,
  77,
  78,
  79,
  80,
  86,
  92,
};

class PeriodicTable extends StatefulWidget {
  const PeriodicTable({super.key});

  @override
  State<PeriodicTable> createState() => _PeriodicTableState();
}

class _PeriodicTableState extends State<PeriodicTable> {
  int _selected = AppVersion.elementNumber;

  static const double cellW = 46;
  static const double cellH = 46;
  static const double gap = 3;
  static const int columns = 18;
  static const int rows = 10;

  // 前三行第 3~12 个格子的空白区用于显示更新日志。
  static const int _logCol = 2;
  static const int _logRow = 0;
  static const int _logCols = 10;
  static const int _logRows = 3;

  double get _totalW => columns * (cellW + gap) - gap;
  double get _totalH => rows * (cellH + gap) - gap;

  @override
  void initState() {
    super.initState();
    ChangelogStore.revision.addListener(_onChangelogChanged);
  }

  @override
  void dispose() {
    ChangelogStore.revision.removeListener(_onChangelogChanged);
    super.dispose();
  }

  void _onChangelogChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: _totalW,
          height: _totalH,
          child: Stack(
            children: [
              _buildChangelogPanel(),
              ..._elements.map(_buildCell),
              _buildPlaceholder('57-71', 5, 2),
              _buildPlaceholder('89-103', 6, 2),
            ],
          ),
        ),
      ),
    );
  }

  /// 前三行空白区：显示当前选中元素对应版本的更新日志。
  Widget _buildChangelogPanel() {
    final name = _selected >= 1 && _selected <= _elementNames.length
        ? _elementNames[_selected - 1]
        : 'Unknown';
    final notes = ChangelogStore.forElement(_selected);
    final versionName = notes?.title ?? 'FGSteam V4 $name';
    final lines = notes?.lines ?? const <String>[];

    return Positioned(
      left: _logCol * (cellW + gap),
      top: _logRow * (cellH + gap),
      width: _logCols * (cellW + gap) - gap,
      height: _logRows * (cellH + gap) - gap,
      // 左右下三个方向加全局默认间距；顶部留白由格子行本身提供。
      child: Padding(
        padding: EdgeInsets.only(
          left: FgSpacing.gap,
          right: FgSpacing.gap,
          bottom: FgSpacing.gap,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              versionName,
              style: FgText.regular(
                fontSize: FgType.medium,
                color: Palette.text,
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: lines.isEmpty
                  ? Center(
                      child: Text(
                        '暂无更新日志',
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.muted,
                        ),
                      ),
                    )
                  : FgLogText(
                      text: lines.join('\n'),
                      textStyle: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.muted,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCell(_Element e) {
    // 只有已分配功能的元素可选；其余格子作为未分配预告保留。
    final available =
        _assignedElements.contains(e.number) ||
        e.number == AppVersion.elementNumber;
    final selected = available && e.number == _selected;
    return Positioned(
      left: e.col * (cellW + gap),
      top: e.row * (cellH + gap),
      width: cellW,
      height: cellH,
      child: GestureDetector(
        onTap: available ? () => setState(() => _selected = e.number) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            // 未推出格子与 57-71 占位格一致：borderSoft 底、无描边、全灰字。
            color: selected
                ? Palette.accent
                : (available ? Palette.card : Palette.borderSoft),
            borderRadius: BorderRadius.circular(6),
            border: available
                ? Border.all(
                    color: selected ? Palette.accent : Palette.border,
                    width: 1,
                  )
                : null,
          ),
          child: Stack(
            children: [
              Positioned(
                left: 4,
                top: 2,
                child: Text(
                  '${e.number}',
                  style: FgText.regular(
                    fontSize: 10,
                    height: 1,
                    color: selected ? Colors.white : Palette.muted,
                  ),
                ),
              ),
              Center(
                child: Text(
                  e.symbol,
                  style: FgText.regular(
                    fontSize: 16,
                    height: 1,
                    color: selected
                        ? Colors.white
                        : (available ? Palette.text : Palette.muted),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholder(String label, int row, int col) {
    return Positioned(
      left: col * (cellW + gap),
      top: row * (cellH + gap),
      width: cellW,
      height: cellH,
      child: Container(
        decoration: BoxDecoration(
          color: Palette.borderSoft,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          child: Text(
            label,
            style: FgText.regular(fontSize: 10, color: Palette.muted),
          ),
        ),
      ),
    );
  }
}
