/// 文件名分型：剥噪声后按形态判型（有码/无码/FC2/素人/
/// 连写 cid/国产成人/欧美/普通影视/未识别）。
///
/// 判型只认有佐证的形态：番号正则、无码与素人厂牌前缀表、
/// 国产厂牌词、欧美厂牌词；都对不上就落普通影视的片名解析，
/// 片名也拆不出才判未识别——绝不硬凑番号。
library;

import '../cloud_drive/cloud_filename.dart';
import 'cid_map.dart';
import 'scrape_models.dart';

/// 无码厂牌前缀（标准横杠番号形）。
const Set<String> uncensoredPrefixes = {
'HEYZO',
'KIN8',
'CARIB',
'CARIBBEAN',
'TRP',
'TRG',
'RHJ',
};

/// 素人厂牌前缀（MGStage 系数字前缀系列的字母段；GANA 与
/// GANZ 是同发行商的姊妹系列，同列）。
const Set<String> amateurPrefixes = {
'SIRO',
'LUXU',
'ARA',
'MAAN',
'MIUM',
'GANA',
'GANZ',
'NAMA',
'MYWIFE',
'ORECO',
};

/// 国产成人厂牌词（中文为主，拉丁只收不易误伤的）。
const List<String> guochanBrandWords = [
'麻豆传媒',
'麻豆',
'天美传媒',
'星空无限',
'星空传媒',
'果冻传媒',
'蜜桃传媒',
'蜜桃',
'皇家华人',
'精东影业',
'爱豆传媒',
'乌托邦',
'兔子先生',
'大象传媒',
'糖心',
'杏吧',
'葡萄传媒',
'香蕉传媒',
'草莓传媒',
'91制片厂',
'乐播传媒',
'抖阴',
'swag',
'MADOU',
'TIANMEI',
];

/// 国产伪番号前缀：只在名字带中文或厂牌词时才认（单 MD-0314
/// 这种纯拉丁串与别家番号撞形，不单独作国产据）。
const Set<String> guochanPseudoPrefixes = {'MD', 'MKY', 'PMC', 'XK', 'GD'};

/// 欧美厂牌词。
const List<String> westernBrandWords = [
'BRAZZERS',
'BANGBROS',
'NAUGHTYAMERICA',
'NAUGHTY AMERICA',
'REALITYKINGS',
'REALITY KINGS',
'BLACKED',
'VIXEN',
'TUSHY',
'DEEPER',
'MOFOS',
'TEAMSKEET',
'DIGITALPLAYGROUND',
'DIGITAL PLAYGROUND',
];

final _videoExt = RegExp(
r'\.(mp4|mkv|avi|mov|wmv|flv|ts|m2ts|webm|rmvb|rm|iso|strm)$',
caseSensitive: false,
);

/// 配信数字前缀：`001HMNF-071`、`016DHT-0282` 这类「数字段＋
/// 字母番号」形态里，数字段是发行渠道加的序号、不是番号本
/// 体，剥掉后才是正番号（HMNF-071 / DHT-0282）。与「番号前
/// 缀搜索兼容」批的正番号归一规则同口径（数字前缀剥离＋大
/// 小写/连字符归一）；该批的归一函数落树后本函数应改指同一
/// 实现（2026-11-29 记账，见 cloud_scrape_auto 批报告）。
///
/// 例外：MGStage 素人标签（259LUXU-1234 型）的数字段是标签
/// 本体——字母段命中 [amateurPrefixes] 时不剥、整段保留。
final _distributorPrefix = RegExp(r'(\d{2,4})([A-Za-z]{2,6})-(\d{2,5})(?!\d)');

/// 把名字里第一处配信前缀番号改写成正番号（无命中原样回）。
String stripDistributorPrefix(String name) {
final m = _distributorPrefix.firstMatch(name);
if (m == null) return name;
final letters = m.group(2)!;
if (amateurPrefixes.contains(letters.toUpperCase())) return name;
return name.replaceRange(m.start, m.end, '$letters-${m.group(3)}');
}

/// 标题清洗：去扩展名、去方括号段（站点/发布组标记）、分隔符
/// 归一、去发行噪声词、去掉番号本身。给标题检索链用。
String cleanScrapeTitle(String rawName, {String removeCode = ''}) {
var name = rawName.trim().replaceAll(_videoExt, '');
name = name.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
name = name.replaceAll(RegExp(r']*】'), ' ');
name = name.replaceAll(RegExp(r'(www\.|https?:\/\/)\S+', caseSensitive: false), ' ');
if (removeCode.isNotEmpty) {
name = name.replaceAll(
RegExp(RegExp.escape(removeCode), caseSensitive: false),
' ',
);
// 连写形也一并去掉（如 SSIS001 / ssis00001 这类残段）。
final joined = removeCode.replaceAll('-', '');
if (joined.isNotEmpty) {
name = name.replaceAll(
RegExp(RegExp.escape(joined), caseSensitive: false),
' ',
);
}
}
name = name.replaceAll(RegExp(r'[._]+'), ' ');
name = name.replaceAll(
RegExp(
r'\b(2160p|1080p|720p|480p|4k|8k|uhd|fhd|hd|x264|x265|h\.?264|h\.?265|hevc|avc|web-?dl|webrip|bluray|bdrip|hdtv|dvdrip|remux|uncensored|无码|無碼|无修正|無修正|中文字幕|字幕|chs|cht|sub)\b',
caseSensitive: false,
),
' ',
);
return name.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _hasCjk(String s) => RegExp(r'[\u4e00-\u9fff]').hasMatch(s);

/// 文件名/文件夹名 → 分型查询。
ScrapeQuery classifyFileName(String rawName) {
final raw = rawName.trim();
final noExt = raw.replaceAll(_videoExt, '');
final upper = noExt.toUpperCase();

// FC2：FC2-PPV-数字 / FC2PPV数字 / FC2-数字。
final fc2 = RegExp(
r'FC2[-_]?(?:PPV[-_]?)?(\d{5,7})',
).firstMatch(upper);
if (fc2!= null) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.fc2,
code: 'FC2-PPV-${fc2.group(1)!}',
);
}

// 无码日期型番号：010123_001 这类 6 位日期＋序号，名字里带
// 无码站厂牌词才认（纯日期串太容易误伤普通文件）。
final dateCode = RegExp(r'(\d{6})[-_](\d{2,3})(?!\d)').firstMatch(upper);
if (dateCode!= null &&
(upper.contains('PONDO') ||
upper.contains('CARIB') ||
upper.contains('MUSUME') ||
upper.contains('PACO') ||
upper.contains('HEYZO'))) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.uncensored,
code: '${dateCode.group(1)}_${dateCode.group(2)}',
);
}

// 配信数字前缀归一：001HMNF-071 剥成 HMNF-071 再判型——不
// 剥会被下面的素人数字标签正则抢中、记成非正番号。
final normalizedUpper = stripDistributorPrefix(upper);

// 素人数字标签：259LUXU-1234 / 200GANA-1234 这种 3 位数字＋
// 字母段的 MGStage 配信标签。
final numericLabel = RegExp(
r'(\d{3}[A-Z]{3,5})-(\d{2,5})(?!\d)',
).firstMatch(normalizedUpper);
if (numericLabel!= null) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.amateur,
code: '${numericLabel.group(1)}-${numericLabel.group(2)}',
);
}

// 连写 cid：任一分隔段整体是 cid 形态。
for (final token in noExt.split(RegExp(r'[._\s\[\]()（）]+'))) {
if (token.length >= 8 && looksLikeCid(token)) {
final cid = token.toLowerCase();
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.cidJoined,
code: cidToCode(cid),
cid: cid,
);
}
}

// 标准番号：字母 2-6＋横杠＋数字 2-5（排除年份形）。
final codeMatch = RegExp(
r'([A-Z]{2,6})-(\d{2,5})(?!\d)',
).firstMatch(normalizedUpper);
String? code;
String? prefix;
if (codeMatch!= null) {
final digits = codeMatch.group(2)!;
final yearLike =
digits.length == 4 &&
(digits.startsWith('19') || digits.startsWith('20'));
if (!yearLike) {
prefix = codeMatch.group(1)!;
code = '$prefix-$digits';
}
}
final hasBrand = guochanBrandWords.any(
(w) => upper.contains(w.toUpperCase()) || raw.contains(w),
);
if (code!= null && prefix!= null) {
if (uncensoredPrefixes.contains(prefix)) {
return ScrapeQuery(rawName: raw, kind: ScrapeKind.uncensored, code: code);
}
if (amateurPrefixes.contains(prefix)) {
return ScrapeQuery(rawName: raw, kind: ScrapeKind.amateur, code: code);
}
if (guochanPseudoPrefixes.contains(prefix) &&
(_hasCjk(raw) || hasBrand)) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.guochan,
code: code,
searchTitle: cleanScrapeTitle(raw, removeCode: code),
);
}
// 无码标记词在名内且有番号：按无码走（流出版常把有码番号
// 标成无码版，链以无码链为准）。
if (upper.contains('UNCENSORED') ||
raw.contains('无码') ||
raw.contains('無碼') ||
raw.contains('无修正') ||
raw.contains('無修正')) {
return ScrapeQuery(rawName: raw, kind: ScrapeKind.uncensored, code: code);
}
return ScrapeQuery(rawName: raw, kind: ScrapeKind.coded, code: code);
}

// 国产成人：厂牌词命中（无番号或番号已在上面处理）。
if (hasBrand) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.guochan,
searchTitle: cleanScrapeTitle(raw),
);
}

// 欧美：厂牌词命中。
if (westernBrandWords.any((w) => upper.contains(w))) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.western,
searchTitle: cleanScrapeTitle(raw),
);
}

// 普通影视：走文件名片名解析；拆不出片名判未识别。
final parsed = parseCloudFileName(raw);
if (parsed.seriesTitle.isNotEmpty) {
return ScrapeQuery(
rawName: raw,
kind: ScrapeKind.normal,
searchTitle: parsed.seriesTitle,
year: parsed.year?? '',
season: parsed.season,
episode: parsed.episode,
);
}
return ScrapeQuery(rawName: raw, kind: ScrapeKind.unknown);
}
