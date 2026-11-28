/// 番号 → DMM cid 映射与 DMM 高清图地址生成。
///
/// 通用规则：前缀小写＋数字左补零到 5 位（MIDV-123 → midv00123、
/// SSIS-1 → ssis00001）。个别厂牌有特殊写法，用覆写表钉住；
/// 推导不出的（如素人 h_ 系 cid）回空，调用方不得硬凑。
library;

/// 前缀覆写：番号前缀（大写）→ cid 前缀。只收有公开工具
/// （MDCx/JavSP 的 cid 前缀表）佐证的常见项，其余走通用规则。
const Map<String, String> cidPrefixOverrides = {
  // FANZA 限定配信常带数字 1 前缀的在通用规则外单独处理不了，
  // 这里只收「字母形态不同」的真覆写：
  'T28': 't28', // TMA 系
  'IDBD': 'idbd', // アイデアポケット合集
  'MIBD': 'mibd',
  'MIZD': 'mizd',
  'MIRD': 'mird',
  'MUCD': 'mucd',
  'ONED': 'oned',
  'ONSD': 'onsd',
  'PPPD': 'pppd',
  'RBD': 'rbd',
  'SAMD': 'samd',
  'SHKD': 'shkd',
  'SOE': 'soe',
  'START': '1start', // SOD Create 的 STAR 系在 FANZA 带 1 前缀
  'STARS': '1stars',
  'SDMU': '1sdmu',
  'SDAB': '1sdab',
  'SDCA': '1sdca',
  'SDDE': '1sdde',
  'SDFE': '1sdfe',
  'SDJS': '1sdjs',
  'SDMF': '1sdmf',
  'SDMM': '1sdmm',
  'SDMS': '1sdms',
  'SDMT': '1sdmt',
  'SDNM': '1sdnm',
  'SDNS': '1sdns',
  'SDNT': '1sdnt',
  'SDSI': '1sdsi',
  'SDSS': '1sdss',
  'SDUA': '1sdua',
  'DV': 'dv', // Alice Japan
  'DVAJ': 'dvaj',
  'KAWD': 'kawd',
};

/// 番号 → cid。认不出回空串。
String codeToCid(String code) {
  final m = RegExp(r'^([A-Za-z]{2,7})-(\d{1,5})$').firstMatch(code.trim());
  if (m == null) return '';
  final prefix = m.group(1)!.toUpperCase();
  final digits = m.group(2)!;
  final cidPrefix = cidPrefixOverrides[prefix] ?? prefix.toLowerCase();
  return '$cidPrefix${digits.padLeft(5, '0')}';
}

/// cid → 番号（连写文件名反解用）。cid 形态不对回空串。
String cidToCode(String cid) {
  final m = RegExp(
    r'^(?:h_\d+)?(\d?)([a-z]{2,7})(\d{5})$',
  ).firstMatch(cid.trim().toLowerCase());
  if (m == null) return '';
  final letters = m.group(2)!;
  final digits = m.group(3)!.replaceFirst(RegExp(r'^0+'), '');
  if (digits.isEmpty) return '';
  return '${letters.toUpperCase()}-$digits';
}

/// 是否像一个连写 cid（文件名分型用）：可选数字/h_ 前缀＋
/// 字母段＋恰好 5 位数字结尾，整体不含横杠。
bool looksLikeCid(String token) {
  final t = token.trim().toLowerCase();
  if (t.contains('-')) return false;
  return RegExp(r'^(?:h_\d+)?\d?[a-z]{2,7}\d{5}$').hasMatch(t);
}

/// DMM 高清图地址（pics.dmm.co.jp 与 awsimgsrc 镜像同路径）。
/// pl＝竖版大封面（实测 800 宽）、ps＝小图、jp-N＝横版剧照。
String dmmPosterUrl(String cid, {bool mirror = false}) => cid.isEmpty
    ? ''
    : '${mirror ? 'https://awsimgsrc.dmm.co.jp/pics_dig' : 'https://pics.dmm.co.jp'}/digital/video/$cid/${cid}pl.jpg';

String dmmFanartUrl(String cid, {int index = 1, bool mirror = false}) =>
    cid.isEmpty
    ? ''
    : '${mirror ? 'https://awsimgsrc.dmm.co.jp/pics_dig' : 'https://pics.dmm.co.jp'}/digital/video/$cid/$cid'
          'jp-$index.jpg';
