import 'dart:async';
import 'dart:io';

import 'app_page_route.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'adult_scrape_service.dart';
import 'app_layout.dart';
import 'atmosphere_background.dart';
import 'catalog_browser.dart';
import 'content_crypto.dart';
import 'crosssite_probe.dart';
import 'crosssite_probe_section.dart';
import 'ios_dialogs.dart';
import 'core_bridge.dart';
import 'cloud_drive/cloud_115_offline.dart';
import 'cloud_drive/cloud_drive_engine.dart';
import 'cloud_drive/cloud_drive_types.dart';
import 'cloud_scrape/scrape_auto_runner.dart';
import 'cloud_scrape/scrape_models.dart';
import 'cloud_scrape/scrape_store.dart';
import 'local_store.dart';
import 'resume_playback.dart';
import 'models.dart';
import 'package:media_kit/media_kit.dart';

import 'playback_queue.dart';
import 'player_picker.dart';
import 'player_screen.dart';
import 'widgets.dart';
import 'sources_screen.dart';
import 'episode_browser.dart';
import 'episode_frame_cache.dart';
import 'episode_frame_service.dart';
import 'episode_preview_card.dart';
import 'frame_extractor.dart';
import 'frame_stills.dart';
import 'nonvideo_content.dart';
import 'follow_state.dart';
import 'hongguo_cloud_records.dart';
import 'hongguo_danmaku.dart';
import 'hongguo_series.dart';
import 'tmdb/tmdb_config.dart';
import 'tmdb/tmdb_metadata.dart';
import 'tmdb/tmdb_service.dart';
import 'viewing_experience_settings.dart';
import 'magnet_engine_service.dart';
import 'actress/actress_avatar.dart';
import 'actress/actress_line_cache.dart';
import 'actress/actress_line_reservation.dart';
import 'actress/actress_magnet_enrich.dart';
import 'actress/actress_magnet_play.dart';
import 'actress/magnet_web_sources.dart';
import 'actress/actress_models.dart';
import 'actress/actress_online_detail.dart';
import 'actress/actress_online_lines.dart';
import 'actress/actress_online_parse.dart';
import 'actress/actress_play.dart';
import 'actress/actress_online_sources.dart';
import 'actress/actress_py_lines.dart';
import 'actress/code_meta_section.dart';
import 'actress/jav_code_meta.dart';
import 'actress/javdb_api.dart';
import 'actress/javdb_detail_panel.dart';
import 'actress/javdb_image.dart';

typedef DetailTagTap =
    void Function(String sourceId, String tagId, String tagName);

/// 详情页换线回调的返回值：下一条线路的详情与起播集序号。
typedef DetailNextLine = ({DramaDetail detail, int episodeIndex});

Drama _dramaWithCover(Drama drama, String cover) => Drama(
  id: drama.id,
  source: drama.source,
  sourceId: drama.sourceId,
  title: drama.title,
  description: drama.description,
  cover: cover,
  episodes: drama.episodes,
  category: drama.category,
  vip: drama.vipStatus,
  heat: drama.heat,
  views: drama.views,
  onlineDate: drama.onlineDate,
  tags: drama.tags,
  releaseStatus: drama.releaseStatus,
  kind: drama.kind,
  folderId: drama.folderId,
  peers: drama.peers,
);

class DetailScreen extends StatefulWidget {
  const DetailScreen({
    super.key,
    required this.drama,
    required this.repository,
    required this.store,
    this.resumeOnOpen = false,
    this.autoPlayOnOpen = false,
    this.autoPlayEpisodeIndex = 0,
    this.initialDetail,
    this.nextLineOnExhausted,
    this.onRetryProbe,
    this.onTagTap,
    this.queue,
    this.playerFactory,
    this.videoBuilder,
    this.javdbStillsClient,
    this.pan115Gateway,
    this.dbCastLoader,
    this.dbEntryLoader,
    this.localMagnetLoader,
    this.webMagnetLoader,
    this.driveScrapeMetaLoader,
    this.codeLineChainBuilder,
    this.codeLineOnlineProbe,
    this.codeLineSlowProbe,
    this.lineCache,
    this.lineReservation,
  });
  final Drama drama;
  final AppRepository repository;
  final LocalStore store;
  final bool resumeOnOpen;

  /// 进页即播：详情取回后立即播 [autoPlayEpisodeIndex] 指定的集
  /// （演员库点卡流程注入，MJV 命中直进详情页并播放）。
  final bool autoPlayOnOpen;
  final int autoPlayEpisodeIndex;

  /// 点卡带进来的候选详情（演员库点作品时数据库那条的集数，直链）：
  /// 站点详情取回是空的（该站未返回详情）时用它的集数播，不丢掉，
  /// 否则明明数据库里有地址也显示“暂时没有可播放的集数”。站点
  /// 有集数时照旧用站点的。不传时行为与此前一字不差。
  final DramaDetail? initialDetail;

  /// 播放耗尽时的换线回调（演员库点卡流程注入）：内嵌播放或跨站
  /// 线路播放耗尽时调用，返回下一条可播线路；返回 null 表示链
  /// 耗尽，保留播放器原错误界面。不传时行为与此前一字不差。
  final Future<DetailNextLine?> Function()? nextLineOnExhausted;

  /// 重试重探回调（演员库点卡流程注入）：播放器报错屏点“重试播放”
  /// 时调——调用方先把链 resetForRetry 再重探，返回下一条可播
  /// 线路；返回 null 表示重探无果，播放器再原地重播同一集。
  /// 不传时重试行为与此前一字不差。只接推出去的播放页，内嵌
  /// 播放器不接（内嵌没有可弹的路由，误接会把详情页本身弹掉）。
  final Future<DetailNextLine?> Function()? onRetryProbe;

  /// 标签点击回调：以 sourceId + tagId 打开该标签的目录列表。
  /// TODO(shell): 目录侧标签列表入口由壳子代理提供并在构造 DetailScreen 时
  /// 注入；未注入时标签仅展示、点击给未接入提示。
  final DetailTagTap? onTagTap;

  /// 进入播放时透传给播放器的列表上下文队列（单集上下滑切条目用）。
  final PlaybackQueue? queue;
  final Player Function()? playerFactory;
  final Widget Function(Widget controls)? videoBuilder;

  /// JavDB 补充链用的接口客户端（剧照补图见 _loadJavdbStills；
  /// 磁力/评论/信息卡系列与评分见 _loadJavdbExtras）。只供测试/
  /// 预览注入，不传时用默认客户端走真接口。
  final JavdbApiClient? javdbStillsClient;

  /// 115 网关（演员库详情页的离线/播放接入，见 _startPan115）：
  /// 演员库入口构造时由 NativeRepository 注入，登录态走网盘
  /// 引擎既有 115 登录；不传时 115 区不出现，其余行为不变。
  /// 只供演员库链与测试注入。
  final Pan115Gateway? pan115Gateway;

  /// 测试注入：详情页演员行的数据库演员查询（按番号查已导入
  /// 女优库）；不传走 code_meta_section 的 dbCastForCode 真库。
  final Future<DbCodeCast> Function(String code)? dbCastLoader;

  /// 测试注入：详情页本地库反查（按番号查已导入女优库的封面/
  /// 简介真值，只填站方详情还空着的字段）；不传走
  /// code_meta_section 的 dbEntryForCode 真库。
  final Future<DbCodeEntry?> Function(String code)? dbEntryLoader;

  /// 测试注入：按番号捞这部作品在已导入库里自带的磁力地址
  /// （详情页磁力线路，见 _loadLocalMagnets）；不传走
  /// actress_magnet_enrich 的 localMagnetUrlsForCode 真库。
  final Future<List<String>> Function(String code)? localMagnetLoader;

  /// 测试注入：本地库没磁力时按番号去磁力站在线补位捞磁
  /// 力（见 _loadWebMagnets）；不传走 magnet_web_sources
  /// 的 WebMagnetSupplement 单例真查。
  final Future<List<MagnetWebHit>> Function(String code)? webMagnetLoader;

  /// 测试注入：网盘作品详情补全链取不到图时，按作品读网盘
  /// 刮削记录的已刮元数据补封面/剧照（见 _loadDriveScrapeImages）；
  /// 不传走共享刮削库真查（driveScrapeMetaForDrama）。
  final Future<ScrapedMeta?> Function(Drama drama)? driveScrapeMetaLoader;

  /// 测试注入：无线路作品的跨站搜线链构造（见
  /// _attachCodeLines）；不传时用 [ActressPlayChain] 真链
  /// （跨站探活 + resolve 预检 + 直链验活的既有竞速口径）。
  final ActressPlayChain Function(String avId)? codeLineChainBuilder;

  /// 测试注入：与跨站链并发的 Dart 在线源探活（123AV/
  /// PH/AV01/Jable，见 _probeOnlineLineCandidates）；不传时
  /// 走真取数。
  final Future<ActressPlayCandidate?> Function(String avId)?
  codeLineOnlineProbe;

  /// 测试注入：慢源（javmenu/memojav）后台探活（见
  /// _probeSlowCodeLines）；不传时走 actressPyLineProbe 真
  /// 探（150 秒长时限，见 kActressSlowPyLineTimeout）。
  final Future<ActressPlayCandidate?> Function(String avId, String sourceId)?
  codeLineSlowProbe;

  /// 测试注入：跨站搜线线路缓存（2026-11-29 用户定版：
  /// 搜到的线路播放成功自动保存、下次打开直接用）；不传
  /// 时用共享的 SharedPreferences 后端一份。缓存全部操作
  /// 吞错，不挡详情页。
  final ActressLineCache? lineCache;

  /// 测试注入：作品预约线路存储（2026-11-30 用户令：预
  /// 约切线——用户给作品指定一条备选线路，播中判死第一
  /// 顺位切它）；不传时用共享的 SharedPreferences 后端
  /// 一份。全部操作吞错，不挡详情页。
  final ActressLineReservation? lineReservation;
  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

/// 无线路作品的后台搜线阶段（见 _DetailScreenState 的
/// _codeLinePhase）：idle 没起跑/不适用；searching 找线中；
/// found 已接入；none 全灭且有来源应答（真没找到）；
/// failed 全灭且无一应答（搜索全失败）。
enum _CodeLinePhase { idle, searching, found, none, failed }

class _DetailScreenState extends State<DetailScreen> {
  DramaDetail? _detail;
  String? _error;
  bool _loading = true;
  Set<String> _frameKeys = {};
  late final EpisodeFrameService _frameService;
  int _generation = 0;
  int _episodePage = 0;
  bool _expandedDescription = false;
  bool _episodesExpanded = false;
  final _episodeAnchor = GlobalKey();
  final _detailScroll = ScrollController();
  bool _initialActionHandled = false;

  /// 无线路作品的跨站搜线接入是否已经起跑（一页只跑一轮，
  /// 见 _attachCodeLines）。
  bool _codeLineAttachStarted = false;

  /// 本页自动接入落定的详情（快源或慢源谁先接入就是谁）：
  /// 慢源迟到结果按它的剧目 id/来源认亲——页面详情还是接
  /// 入的这一份才许追加线路，已被换掉（库线路顶上/页面重
  /// 载）就丢弃，见 _absorbSlowCodeLine。
  DramaDetail? _codeLineAttachedDetail;

  /// 线路缓存（见 widget.lineCache）：搜线/缓存线路的读、
  /// 播放成功回写、死线删除都走它。
  late final ActressLineCache _lineCache = widget.lineCache ?? ActressLineCache();

  /// 预约线路存储（见 widget.lineReservation）：用户给这
  /// 部作品指定的备选线路，播中判死时第一顺位切它（见
  /// _switchToNextCodeLine）。
  late final ActressLineReservation _lineReservation =
      widget.lineReservation ?? ActressLineReservation();

  /// 本页作品的预约线路（进页时按番号从存储读回）：没设
  /// 过为 null；切线顺序与「备选线路」行都按它走。
  ReservedActressLine? _reservedLine;

  /// 本页作品番号（extractAvId 的展示形）：_attachCodeLines
  /// 起跑时记下，保存/失效钩子按它读写缓存（缓存内部再归一）。
  String _pageAvId = '';

  /// 当前接入的主线路是不是从缓存摆出来的：是时点播耗尽
  /// 走缓存失效回落（删死线、重搜），见 _fallbackFromCachedLine。
  bool _codeLineFromCache = false;

  /// 接入前的空线路详情：缓存线路失效回落时先退回它再重
  /// 跑接入，页面不留着已死的缓存线路当详情。
  DramaDetail? _preAttachEmptyDetail;

  /// 本页会话里已经真播成功过的来源 id：缓存失效判定用
  /// ——成功过的来源不因之后某一集失败被整条误删。
  final Set<String> _lineSuccessSources = {};

  /// 追加线路（慢源迟到/缓存多源）的整份候选详情，按来源
  /// 存：追加进去的集播成功时按整份存缓存，不能只存追加
  /// 的那几集。
  final Map<String, DramaDetail> _appendedLineDetails = {};

  /// 缓存失效回落正在跑（防播放器耗尽回调并发重复触发）。
  bool _cacheFallbackRunning = false;

  /// 搜线备线状态（2026-11-29 用户令：进详情页就后台搜线
  /// 测速、名单隐藏、点播秒开）：只给无线路作品的状态区看
  /// ——找线中一句「正在找最快的线路…」，全灭一句「暂无可
  /// 播线路」（搜索全失败与真没找到分开一句）。有库线路的
  /// 作品状态恒 idle，备线在后台备着、界面无感。
  _CodeLinePhase _codeLinePhase = _CodeLinePhase.idle;

  /// 本轮搜线有没有哪家真正应答过（区分全灭文案两态）。
  bool _codeLineAnyAnswered = false;
  bool _codeLineChainDone = false;
  bool _codeLineOnlineDone = false;
  int _codeLineSlowPending = 0;

  /// 没进当前详情线路组的备选线路（库线路在场时搜到的、
  /// 或接入后多余的），按测速序排好：播中当前线路死了按
  /// 序顶上，不弹名单、不让用户选。
  final List<ActressPlayCandidate> _preparedBackups = [];

  /// 已经顶上过又死了的备选来源（防同一条死线反复顶）。
  final Set<String> _triedBackupSources = {};

  /// 本轮切线链里是否发生过预约跳线：跳线会越过中间的
  /// 线路块，那些块没试过——预约线路自身判死后收尾时回
  /// 头扫一遍未试块（见 _switchToNextCodeLine 末段），免
  /// 得明明还有活线却停播。没跳过线时此旗为假、收尾不
  /// 触发，无预约行为逐字不变。
  bool _reservedJumpUsed = false;

  /// 各来源最近一次实测耗时（毫秒）：线路播成功写缓存时
  /// 带上，下次打开按速度序。
  final Map<String, int> _codeLineProbeMs = {};

  /// 主线路最近一次真起播的集序号：播中耗尽时据它认是哪
  /// 条线路块死的（见 _switchToNextCodeLine）。
  int _lastStartedEpisodeIndex = 0;
  int? _embeddedIndex;
  bool _audioLine = false;
  double _embeddedPosition = 0;
  GlobalKey? _embeddedKey;
  bool _embeddedFullscreen = false;
  late final int _profileEpoch;
  ViewingExperienceSettings _viewing = const ViewingExperienceSettings();
  TmdbConfig _tmdbConfig = const TmdbConfig();
  TmdbMetadata? _tmdb;

  /// 头区演员行匹配结果（番号 → 演员与导演）：详情加载后按番号查
  /// 三站元数据 + 已导入数据库演员（与 CodeMetaSection 同一份匹配）。
  /// null = 未匹配到或尚未查完，头区不画演员行。
  CodeMeta? _codeMeta;

  /// JavDB 补充链用的客户端：构造方注入优先，否则本页自建
  /// 一个（无请求时不产生流量）。
  late final JavdbApiClient _javdbStillsClient =
      widget.javdbStillsClient ?? JavdbApiClient();

  /// 截帧补剧照（2026-11-30）：剧照链走完仍空时，起播后从
  /// 可播流截帧落盘补上（见 frame_stills.dart）。执行体全程
  /// 静默，失败不影响开页与播放。
  final FrameStillsSupplement _frameStills = FrameStillsSupplement();

  /// 本页已试过截帧的番号：同页同番号只试一次（截空也不在
  /// 本页反复截；重开页面是新 State、会再试一次）。
  final Set<String> _frameStillsAttempted = {};

  /// 网盘刮削补图（2026-11-30）的来源留痕：本页剧照里哪些
  /// 是网盘刮削图、当前封面是不是刮削图——真图链（JavDB 真
  /// 剧照/本地库封面/磁力补全封面）后来取到时据此整组替换，
  /// 刮削图只顶空缺、不冒充详情真图。换片时随 _load 复位。
  final Set<String> _driveScrapeStillUrls = {};
  String _driveScrapeCoverUrl = '';

  bool _stillsAreDriveScrape(List<String> stills) =>
      stills.isNotEmpty && stills.every(_driveScrapeStillUrls.contains);

  bool _coverIsDriveScrape(String cover) =>
      cover.isNotEmpty && cover == _driveScrapeCoverUrl;

  /// JavDB 按番号补的磁力（_loadJavdbExtras 填）：空时磁力区
  /// 不显示。2026-11-30 起点按走播放（MagnetLineLauncher，
  /// 与本地库磁力同一条链），复制降为行尾按钮——在线独有
  /// 作品（本地库无同番号行）也要有可播磁力路（用户令：播
  /// 放线路＝本地＋在线＋磁力/网盘多路并存）。不并入
  /// _detail.magnets——通用 _magnetSection 的点按口径是
  /// 「暂不支持播放」提示，改它会动通用详情页既有行为。
  List<MagnetLink> _javdbMagnets = const [];

  /// JavDB 按番号补的评论（_loadJavdbExtras 填）：空时底部
  /// 面板的评论页签不出现，只读展示。
  List<JavdbReview> _javdbReviews = const [];

  /// JavDB 相关清单（_loadJavdbExtras 填）：收录了这部作品
  /// 的用户清单；空时底部面板的相关清单页签不出现。
  List<JavdbRelatedList> _javdbRelatedLists = const [];

  /// 本页解析到的 JavDB 作品 id（_loadJavdbExtras 命中后
  /// 存）：评论切换排序时按它重取，不用再搜番号。
  String _javdbMovieId = '';

  /// 评论当前排序（hotly 热门 / recently 最新，照 AvPlay
  /// JavDbReviewSort 两值），默认热门。
  String _javdbReviewsSort = 'hotly';

  /// AvPlay 版式（2026-11-27 问题 3 扩围）：JavDB v4 详情的
  /// 原标题——与当前标题不同才有值，大标题旁出「翻译」切换。
  String _javdbOriginTitle = '';
  bool _showOriginTitle = false;

  /// 「她们还演出过」：v4 详情 actor_movies（已剔本片）；
  /// 空时整区不出。存 JavdbMovie 本体，卡片要番号+标题两行。
  List<JavdbMovie> _javdbActorMovies = const [];

  /// 本页「相关推荐」是不是 JavDB relative_movies 补的：
  /// 是则区标题照 AvPlay 叫「你可能也喜欢」。
  bool _relatedFromJavdb = false;

  /// 115 区状态（_startPan115 / _pollPan115 维护）：未登录只
  /// 显示一行提示；网盘已存该番号文件时出播放行；已自动离
  /// 线未下完时显示进度，下完转播放行；都没命中整区不显示。
  bool _pan115LoginHint = false;
  CloudDriveFile? _pan115File;
  bool _pan115Submitted = false;
  double? _pan115Percent;

  /// 已启动过 115 流程（防重复进入）；_pan115Checked 在
  /// 「已登录且网盘无文件、无在跑任务」确认后置真，磁力到
  /// 齐后 _maybeSubmitPan115 只在此后才许提交。
  bool _pan115Started = false;
  bool _pan115Checked = false;
  Timer? _pan115Timer;

  /// 本地库磁力线路（2026-11-29 磁力三腿接通）：这部作品在
  /// 已导入库里自带的磁力地址（_loadLocalMagnets 按番号捞），
  /// 非空时出「磁力」线路行（见 _localMagnetSection），点播
  /// 走 MagnetLineLauncher——P2P 直连边下边播第一路、播不了
  /// 自动落 115 离线链。此前磁力作品进本页只有 0 集空态、
  /// 自带磁力从没被读过，是「有资源却不能播」的断环。
  List<String> _localMagnets = const [];

  /// 在线磁力补位（2026-11-30）：本地库没磁力时按番号去磁
  /// 力站（magnet_web_sources 名单，当前 JavPK）查回的磁力
  /// （_loadWebMagnets 填），出「磁力链接」在线补位区（见
  /// _webMagnetSection），点播/复制/115 口径与 JavDB 磁力
  /// 区一致；本地有磁力时不查、整区不出现。
  List<MagnetWebHit> _webMagnets = const [];

  /// 站方详情磁力（2026-12-01 1wk 全量补齐）：py 站详情自
  /// 带的磁力表经 PyContract 映射进 _detail.magnets。此前
  /// 它们只在通用 _magnetSection 里以「暂不支持播放」展示、
  /// 也进不了 115 自动离线候选——用户实报「磁力自动离线这
  /// 个都没有」。本 getter 只对 py 源详情接管这批磁力（见
  /// _stationMagnetSection：点按播放、行尾复制、并入离线
  /// 候选与任务匹配，口径与 JavDB/补位区一致）；jar 等其
  /// 他来源的 _detail.magnets 维持原展示口径不动。
  List<MagnetLink> get _stationMagnets =>
      NativeRepository.isPySource(_detail?.drama.source ?? widget.drama.source)
      ? (_detail?.magnets ?? const <MagnetLink>[])
      : const <MagnetLink>[];
  bool _magnetLineBusy = false;
  String _magnetLineStatus = '';
  bool _p2pLineAvailable = false;
  MagnetLineLauncher? _magnetLauncher;

  /// 推荐视频（本站同分类优先）：空时推荐区隐藏，不留空壳。
  List<Drama> _recommended = const [];

  /// 文件夹详情的作品列表（vod_tag='folder' 的详情，如 MissAV 女优
  /// folder）：详情加载后以 folderId/id 作 category 调目录，画成
  /// 作品卡片网格，不画选集区；目录失败/回空时退回选集 UI 并提示重试。
  List<Drama> _folderItems = const [];
  bool _folderLoading = false;
  bool _folderLoadingMore = false;
  bool _folderFailed = false;
  bool _folderMoreFailed = false;
  bool _folderHasMore = false;
  int _folderPage = 1;
  // 站方相关接口返回的相关季：只作相关剧集区的优先数据，接口不可
  // 用时该区回落标题规律；空时不额外占位。
  List<HongguoRelatedWork> _apiRelated = const [];
  Widget? get _sourceDiagnostics => widget.repository.supportsSourceManagement
      ? SourceDiagnosticsButton(
          repository: widget.repository,
          store: widget.store,
          drama: widget.drama,
        )
      : null;

  @override
  void initState() {
    super.initState();
    _profileEpoch = widget.store.profileEpoch;
    widget.store.addListener(_onStoreChanged);
    // 未播集真帧：后台取帧服务随详情页创建，复用播放链解析、
    // 原生取帧、现有帧缓存；帧到后并入 _frameKeys，网格卡刷新显示。
    final extractor = FrameExtractor();
    _frameService = EpisodeFrameService(
      resolve: widget.repository.resolve,
      extract: extractor.extract,
      release: widget.repository.release,
      cachedKeys: () => _frameKeys,
      onFrame: (key) {
        if (mounted) {
          setState(() => _frameKeys = {..._frameKeys, key});
        }
      },
    );
    _load();
    unawaited(_loadViewing());
    unawaited(_loadFrameKeys());
  }

  @override
  void didUpdateWidget(covariant DetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
  }

  @override
  void dispose() {
    _pan115Timer?.cancel();
    // 磁力 P2P 任务：真离开详情页时停掉（播放器在本页下层时
    // 不销毁，不会误停正在播的任务；口径同片库详情页）。
    final coordinator = _magnetLauncher?.activeCoordinator;
    final engineClient = coordinator?.currentClient;
    final engineTaskId = coordinator?.currentTaskId;
    if (engineClient != null && engineTaskId != null) {
      unawaited(engineClient.stopTask(engineTaskId));
    }
    _frameService.dispose();
    _detailScroll.dispose();
    widget.store.removeListener(_onStoreChanged);
    _generation++;
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadViewing() async {
    final settings = await ViewingExperienceSettings.load();
    final tmdb = await TmdbConfig.load();
    if (mounted) {
      setState(() {
        _viewing = settings;
        _tmdbConfig = tmdb;
      });
    }
  }

  /// 头区演员行：按番号查三站元数据 + 已导入数据库演员（与 CodeMetaSection
  /// 同一份匹配，见 code_meta_section.dart）。代次守卫：刷新后旧
  /// 结果不再写回。查不到时 _codeMeta 为 null，头区不画演员行、
  /// 标签照常显示。
  Future<void> _refreshCodeMeta(Drama drama, int generation) async {
    final meta = await loadCodeMetaForDrama(
      dramaId: drama.id,
      title: drama.title,
      sourceId: drama.sourceId,
      dbCastLoader: widget.dbCastLoader,
    );
    if (!mounted || generation != _generation) return;
    // 本地元数据没查到时不要把 JavDB 补充链（_loadJavdbExtras）
    // 已经补上的演员行冲掉：两条链并发，先到先得、都不编数据。
    if (meta == null && _codeMeta != null) return;
    setState(() => _codeMeta = meta);
  }

  /// 剧照补图（2026-11-26）：本地库 / who's 等入口打开的作品
  /// 详情自带剧照为空时，按番号去 JavDB 接口补预览图（番号精
  /// 确相等才认，见 actressJavdbStillsSupplement）。与
  /// _refreshCodeMeta 同一处后台补充链：不挡开页、不报错、
  /// 拉不到保持空、已有剧照不覆盖。JavDB 入口的作品开页时
  /// 已按作品 id 拉过详情补充（openJavdbWork），这里不重复
  /// 拉。代次守卫：换片后旧结果不再写回；写回前再查一次剧
  /// 照仍为空（期间页面自带剧照若已补上就不覆盖）。
  ///
  /// 2026-11-30 截帧垫底：JavDB 也没补上时，再看落盘截帧
  /// 缓存（以前起播时截的帧）——命中直接贴、二次打开直接
  /// 出。写回守卫放宽一档：当前剧照若全是截帧，真剧照整组
  /// 替换（真剧照永远优先，见 frame_stills.dart 红线）。
  Future<void> _loadJavdbStills(Drama drama, int generation) async {
    final detail = _detail;
    if (detail == null || detail.stills.isNotEmpty) return;
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return;
    if (drama.source != 'javdb') {
      final stills = await actressJavdbStillsSupplement(
        current: detail.stills,
        code: avId,
        client: _javdbStillsClient,
      );
      if (!mounted || generation != _generation) return;
      final current = _detail;
      if (current != null &&
          stills.isNotEmpty &&
          (current.stills.isEmpty ||
              stillsAreAllFrames(current.stills) ||
              _stillsAreDriveScrape(current.stills))) {
        setState(() {
          _detail = current.withStills(stills);
        });
        return;
      }
    }
    await _applyCachedFrameStills(avId, generation);
  }

  /// 截帧缓存垫底：番号在截帧缓存里有帧且当前剧照仍为空
  /// 时，把帧路径贴进剧照区。缓存读失败当作没有。
  Future<void> _applyCachedFrameStills(String avId, int generation) async {
    final paths = await FrameStillsCache.instance.pathsFor(avId);
    if (!mounted || generation != _generation || paths.isEmpty) return;
    final current = _detail;
    if (current == null || current.stills.isNotEmpty) return;
    setState(() {
      _detail = current.withStills(paths);
    });
  }

  /// 起播后截帧补剧照（2026-11-30）：当前剧照为空、番号可
  /// 提取、起播计划有真地址时才跑；本页同番号只试一次。截
  /// 成落盘后页面还开着且剧照仍为空才刷新——期间真剧照补
  /// 上了就不贴（真剧照优先）。全程静默，失败保持空，绝不
  /// 影响播放。
  Future<void> _maybeCaptureFrameStills(PlaybackPlan plan) async {
    if (plan.url.isEmpty) return;
    final detail = _detail;
    if (detail == null || detail.stills.isNotEmpty) return;
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return;
    if (!_frameStillsAttempted.add(avId)) return;
    final generation = _generation;
    final paths = await _frameStills.capture(code: avId, plan: plan);
    if (!mounted || generation != _generation || paths.isEmpty) return;
    final current = _detail;
    if (current == null || current.stills.isNotEmpty) return;
    setState(() {
      _detail = current.withStills(paths);
    });
  }

  /// 本地库反查补封面/简介（2026-11-28 片库详情对齐批）：按
  /// 番号去已导入女优库查真值回填——只填详情里还空着的封面/
  /// 简介/发行日期，站方与 JavDB 已给的一律不覆盖；没导入
  /// 库、查不到、或字段全有值时整路跳过，保持空、不编造。
  /// 与 _loadJavdbStills 同一处后台补充链：不挡开页、不报错；
  /// 代次守卫：换片后旧结果不再写回，写回前再查一次字段
  /// 仍为空（期间别的补充链先填上就不覆盖）。
  Future<void> _loadLocalLibraryEntry(Drama drama, int generation) async {
    final detail = _detail;
    if (detail == null) return;
    if (detail.drama.cover.isNotEmpty &&
        detail.drama.description.isNotEmpty &&
        detail.drama.onlineDate.isNotEmpty) {
      return;
    }
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return;
    final entry = await (widget.dbEntryLoader ?? dbEntryForCode)(avId);
    if (entry == null || !mounted || generation != _generation) return;
    final current = _detail;
    if (current == null) return;
    // 网盘刮削补的封面只是垫底（2026-11-30）：本地库真封面
    // 后来到时照样替换，不被刮削图挡住。
    final needsCover =
        (current.drama.cover.isEmpty ||
            _coverIsDriveScrape(current.drama.cover)) &&
        entry.cover.isNotEmpty;
    final needsIntro =
        current.drama.description.isEmpty && entry.content.isNotEmpty;
    final needsDate =
        current.drama.onlineDate.isEmpty && entry.pubdate.isNotEmpty;
    if (!needsCover && !needsIntro && !needsDate) return;
    final patch = Drama(
      id: current.drama.id,
      source: current.drama.source,
      title: current.drama.title,
      cover: needsCover ? entry.cover : '',
      description: needsIntro ? entry.content : '',
      onlineDate: needsDate ? entry.pubdate : '',
    );
    setState(() {
      if (needsCover) _driveScrapeCoverUrl = '';
      _detail = current.withDrama(current.drama.merge(patch));
    });
  }

  /// 网盘刮削补图（2026-11-30 用户新规矩「网盘视频取不到
  /// 详情页就使用网盘刮出来的图片」）：只对网盘站（cloud:）
  /// 作品跑——详情补全链走完封面/剧照仍有空缺时，读这部文件
  /// 在网盘刮削记录里已刮到的图片顶上（封面位认
  /// meta.coverUrl、剧照位认 meta.stills）。与既有补充链同
  /// 一处后台链：不挡开页、不报错；只顶空缺（写回前再查一
  /// 次，期间真图先到就不覆盖），刮削记录也没图时保持现行
  /// 空态、不编造。来源留痕：封面记进 _driveScrapeCoverUrl、
  /// 剧照组记进 _driveScrapeStillUrls，真图后来到时整组替换
  /// （见 _loadJavdbStills / _applyJavdbExtra /
  /// _loadLocalLibraryEntry 的写回守卫），不冒充 JavDB 剧照。
  /// 引擎的「封面：<来源>」标签片说的是网盘卡片封面来源、
  /// 既有补充链补封面也都不动它，本链照旧不动。
  Future<void> _loadDriveScrapeImages(Drama drama, int generation) async {
    if (!CloudDriveEngine.isCloudSource(drama.source)) return;
    final detail = _detail;
    if (detail == null) return;
    if (detail.drama.cover.isNotEmpty && detail.stills.isNotEmpty) return;
    ScrapedMeta? meta;
    try {
      meta = await (widget.driveScrapeMetaLoader ?? _defaultDriveScrapeMeta)(
        drama,
      );
    } catch (_) {
      meta = null;
    }
    final found = meta;
    if (found == null || !mounted || generation != _generation) return;
    final current = _detail;
    if (current == null) return;
    final needsCover =
        current.drama.cover.isEmpty && found.coverUrl.isNotEmpty;
    final needsStills =
        found.stills.isNotEmpty &&
        (current.stills.isEmpty || stillsAreAllFrames(current.stills));
    if (!needsCover && !needsStills) return;
    setState(() {
      var next = current;
      if (needsCover) {
        final patch = Drama(
          id: current.drama.id,
          source: current.drama.source,
          title: current.drama.title,
          cover: found.coverUrl,
        );
        next = next.withDrama(next.drama.merge(patch));
        _driveScrapeCoverUrl = found.coverUrl;
        // 背景图空时一并垫上（引擎口径 backdrop 镜像封面；
        // 刮削有 fanart 时优先用 fanart）。
        if (next.backdrop.isEmpty) {
          next = detailWithBackdrop(
            next,
            found.fanartUrl.isNotEmpty ? found.fanartUrl : found.coverUrl,
          );
        }
      }
      if (needsStills) {
        _driveScrapeStillUrls
          ..clear()
          ..addAll(found.stills);
        next = next.withStills(found.stills);
      }
      _detail = next;
    });
  }

  /// 网盘刮削补图的真查：走全应用共享的那一份刮削库（与后
  /// 台自动刮削队列同一实例，见 CloudScrapeAutoRunner 的
  /// sharedStore），不另开实例免得两份同写一文件互相覆盖。
  Future<ScrapedMeta?> _defaultDriveScrapeMeta(Drama drama) async {
    final store = await CloudScrapeAutoRunner.instance.sharedStore();
    return driveScrapeMetaForDrama(store, drama);
  }

  /// JavDB 作品摘要 → 详情页用的 Drama（身份走 javdb 源，
  /// 点开后新详情页会按 sourceId 直接走 v4 详情补充链）。
  Drama _javdbMovieDrama(JavdbMovie movie) => Drama(
    id: 'javdb:${movie.id}',
    source: 'javdb',
    sourceId: movie.id,
    title: movie.title.isNotEmpty ? movie.title : movie.number,
    cover: movie.poster,
    onlineDate: movie.releaseDate,
  );

  /// JavDB 补充第二路（2026-11-26）：磁力区 + 评论区 + 信息卡
  /// 的系列/评分，与 _loadJavdbStills 同一处后台补充链。按番
  /// 号精确命中 JavDB 作品后并行取四路（磁力、评论、详情、
  /// 相关清单——2026-11-28 批次五加），
  /// 每路独立约 6 秒超时、独立失败回空：没数据整区不显示、
  /// 不挡开页、不弹窗。JavDB 入口的作品 sourceId 就是 JavDB
  /// 作品 id，直接用、不再搜索。系列/评分只在详情自带
  /// extraInfo 没有同名行时才并入（本地库自带真值照旧优先），
  /// 评分照接口原值、人数照接口原值，都没给就不显示、不编。
  Future<void> _loadJavdbExtras(Drama drama, int generation) async {
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return;
    final client = _javdbStillsClient;
    var movieId = '';
    if (drama.source == 'javdb' && drama.sourceId.isNotEmpty) {
      movieId = drama.sourceId;
    } else {
      try {
        final hits = await client
            .searchMovies(avId)
            .timeout(const Duration(seconds: 6));
        for (final hit in hits) {
          // 序号前缀兼容（2026-11-29）：等价键集合交集认亲，
          // 不再要求裸键全等。
          if (hit.id.isNotEmpty && avCodeKeysOverlap(hit.number, avId)) {
            movieId = hit.id;
            break;
          }
        }
      } catch (error) {
        // 接口路失败（2026-11-30：搜索改必须登录、内置账
        // 号被封后恒失败）：记落盘日志、落网页路兜底，不再
        // 静默整链退出（此前页面只剩站方数据、无处查因）。
        unawaited(
          javdbEnrichFailureLog('extras api-search code=$avId err=$error'),
        );
      }
    }
    if (movieId.isEmpty) {
      await _loadJavdbExtrasOnWeb(drama, generation, avId);
      return;
    }
    final magnetsFuture = () async {
      try {
        return await client
            .movieMagnets(movieId)
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        return const <MagnetLink>[];
      }
    }();
    final reviewsFuture = () async {
      try {
        return await client
            .movieReviews(movieId, sort: _javdbReviewsSort)
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        return const <JavdbReview>[];
      }
    }();
    final listsFuture = () async {
      try {
        return await client
            .movieRelatedLists(movieId)
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        return const <JavdbRelatedList>[];
      }
    }();
    final extraFuture = () async {
      try {
        return await client
            .movieExtra(movieId)
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        return const JavdbMovieExtra();
      }
    }();
    final magnets = await magnetsFuture;
    final reviews = await reviewsFuture;
    final extra = await extraFuture;
    final lists = await listsFuture;
    if (!mounted || generation != _generation) return;
    setState(() {
      _javdbMovieId = movieId;
      if (magnets.isNotEmpty) {
        _javdbMagnets = magnets;
        // JavDB 磁力同样走磁力播放链（见 _playableMagnetUrls）：
        // 磁力行副标的「可播」判定一并点亮。
        _p2pLineAvailable = true;
      }
      if (reviews.isNotEmpty) _javdbReviews = reviews;
      if (lists.isNotEmpty) _javdbRelatedLists = lists;
    });
    _applyJavdbExtra(extra, avId, drama, movieId);
    // 磁力到齐后 115 自动离线才有提交对象（_startPan115 已
    // 确认网盘无文件/无在跑任务时才真提交，去重在方法内）。
    unawaited(_maybeSubmitPan115(avId, generation));
  }

  /// JavDB 补充第二路的网页兜底（2026-11-30）：接口路拿不
  /// 到作品（搜索要登录、内置账号被封，见 javdb_api 文件
  /// 头复探）时，同一套补全链落 JavDB 网页镜像——免登录、
  /// 同一个 JavDB。网页只有详情数据（演员/剧照/评分/标
  /// 签/信息行），磁力/评论/清单仍是接口路专属、这边保持
  /// 空区；合并走与接口路共用的 _applyJavdbExtra，口径逐
  /// 字一致。失败记落盘日志、不挡页面。
  Future<void> _loadJavdbExtrasOnWeb(
    Drama drama,
    int generation,
    String avId,
  ) async {
    final client = _javdbStillsClient;
    try {
      final hit = await client
          .searchMovieOnWeb(avId)
          .timeout(const Duration(seconds: 20));
      if (hit == null) {
        unawaited(javdbEnrichFailureLog('extras web code=$avId miss'));
        return;
      }
      final extra = await client
          .movieExtraOnWeb(hit.id)
          .timeout(const Duration(seconds: 20));
      if (!mounted || generation != _generation) return;
      if (extra.actors.isEmpty &&
          extra.stills.isEmpty &&
          extra.extraInfo.isEmpty &&
          extra.tags.isEmpty &&
          extra.score.isEmpty &&
          extra.originTitle.isEmpty) {
        return;
      }
      _applyJavdbExtra(extra, avId, drama, '');
    } catch (error) {
      unawaited(
        javdbEnrichFailureLog('extras web code=$avId err=$error'),
      );
    }
  }

  /// JavDB 详情补充（JavdbMovieExtra）并进页面：接口路与
  /// 网页路共用同一份合并逻辑（2026-11-30 自 _loadJavdbExtras
  /// 抽出）。演员补头区演员行、剧照补剧照区、系列/评分并
  /// 信息卡、标签并标签行、相关推荐与演员其他作品存状
  /// 态——全部只认真返回，本地已有的一律优先不覆盖。
  void _applyJavdbExtra(
    JavdbMovieExtra extra,
    String avId,
    Drama drama,
    String movieId,
  ) {
    setState(() {
      // JavDB v4 详情的演员/剧照并进页面（2026-11-27）：本地
      // 番号元数据没查到（_codeMeta 为空）时用接口演员补头区
      // 演员行（头像+名字，照 _castChipsRow 的数据形状合成
      // CodeMeta）；详情页自带剧照为空时用接口预览图补剧照
      // 区。此前 extra.actors 取回来根本没往页面上传、剧照
      // 补充链又对 javdb 源跳过，JavDB 详情页恒无演员无剧照。
      // 2026-11-30 放宽一档：本地元数据在、但演员名单是空
      // 的（库里有这部片却没关联演员）时也补——其余字段
      // （导演/厂商/年份）仍以本地为准，不覆盖。
      final existingMeta = _codeMeta;
      if (extra.actors.isNotEmpty &&
          (existingMeta == null || existingMeta.cast.isEmpty)) {
        var director = existingMeta?.director ?? '';
        if (director.isEmpty) {
          for (final row in extra.extraInfo) {
            if (row.$1 == '导演') director = row.$2;
          }
        }
        _codeMeta = CodeMeta(
          code: existingMeta?.code ?? avId,
          title: existingMeta?.title ?? '',
          titleAlts: existingMeta?.titleAlts ?? const [],
          year: existingMeta?.year,
          director: director,
          maker: existingMeta?.maker ?? '',
          female: [for (final actor in extra.actors) actor.name],
          male: const [],
          femaleAvatars: [
            for (final actor in extra.actors) actor.avatarUrl,
          ],
          maleAvatars: existingMeta?.maleAvatars ?? const [],
        );
      }
      var detail = _detail;
      // 真剧照优先（2026-11-30）：当前剧照全是截帧时，接口
      // 真剧照整组替换；混有真剧照或已有真剧照一律不覆盖。
      // 网盘刮削补图同理（2026-11-30）：全是刮削图时真剧照
      // 整组替换，刮削图只顶空缺。
      if (detail != null &&
          extra.stills.isNotEmpty &&
          (detail.stills.isEmpty ||
              stillsAreAllFrames(detail.stills) ||
              _stillsAreDriveScrape(detail.stills))) {
        detail = detail.withStills(extra.stills);
        _detail = detail;
      }
      if (detail != null) {
        var series = '';
        for (final row in extra.extraInfo) {
          if (row.$1 == '系列') series = row.$2;
        }
        final additions = <(String, String)>[
          if (series.isNotEmpty &&
              !detail.extraInfo.any((row) => row.$1 == '系列'))
            ('系列', series),
          if (extra.score.isNotEmpty &&
              !detail.extraInfo.any((row) => row.$1 == '评分'))
            (
              '评分',
              extra.scoreCount > 0
                  ? '${extra.score}（共 ${extra.scoreCount} 人评分）'
                  : extra.score,
            ),
        ];
        if (additions.isNotEmpty) {
          _detail = detail.withExtraInfo([
            ...detail.extraInfo,
            ...additions,
          ]);
        }
        // AvPlay 版式补齐（2026-11-27）：相关分类并进标签行、
        // 相关推荐空时用 relative_movies 补、原标题与演员其
        // 他作品存状态供大标题切换与「她们还演出过」区用。
        // 全部只认接口真返回，本地已有的一律优先不覆盖。
        var current = _detail ?? detail;
        if (extra.tags.isNotEmpty) {
          final have = current.tags.map((t) => t.name.trim()).toSet();
          final merged = <DetailTag>[
            ...current.tags,
            for (final name in extra.tags)
              if (!have.contains(name.trim())) DetailTag(id: name, name: name),
          ];
          if (merged.length != current.tags.length) {
            current = current.withTags(merged);
            _detail = current;
          }
        }
        if (extra.relativeMovies.isNotEmpty && current.related.isEmpty) {
          _detail = current.withRelated([
            for (final movie in extra.relativeMovies.take(12))
              _javdbMovieDrama(movie),
          ]);
          _relatedFromJavdb = true;
        }
      }
      if (extra.originTitle.isNotEmpty && extra.originTitle != drama.title) {
        _javdbOriginTitle = extra.originTitle;
      }
      if (extra.actorMovies.isNotEmpty) {
        _javdbActorMovies = [
          for (final movie in extra.actorMovies)
            if (movie.id != movieId &&
                !avCodeKeysOverlap(movie.number, avId))
              movie,
        ].take(12).toList();
      }
    });
  }

  /// 打开时按需补全（2026-11-29 21:05 总原则）：只查这一
  /// 部、只补失效字段——标题缺失/是磁力哈希串、封面缺失才
  /// 触发（本地同番号关联→JavDB 搜，结果落覆盖层，读取优
  /// 先于库原值）；两样都好整路跳过、零站点请求。回来后
  /// 只回填仍坏的字段，好字段逐字不动。播放链接失效的替
  /// 换走跨站搜线链＋线路缓存（_attachCodeLines 与
  /// _recordLineSuccess 既有路），磁力链失效走
  /// MagnetLineLauncher 的 P2P→115 离线衔接。
  Future<void> _enrichOpenedWork(Drama drama, int generation) async {
    final titleBad =
        drama.title.trim().isEmpty || isMagnetHashText(drama.title);
    if (!titleBad && drama.cover.isNotEmpty) return;
    final code = _magnetWorkAvId(drama);
    if (code == null || code.isEmpty) return;
    final record = await MagnetEnrichService.instance.resolveOnOpen(code);
    if (record == null) return;
    _applyEnrichRecord(record, generation);
  }

  /// 补全回填：只动仍失效的字段（封面仍空、标题仍缺失/
  /// 哈希），其余逐字保留。
  void _applyEnrichRecord(MagnetEnrichRecord record, int generation) {
    if (!mounted || generation != _generation) return;
    final current = _detail;
    if (current == null) return;
    final titleBad =
        current.drama.title.trim().isEmpty ||
        isMagnetHashText(current.drama.title);
    // 网盘刮削补的封面只是垫底（2026-11-30）：补全真封面
    // 后来到时照样替换，不被刮削图挡住。
    final needsCover =
        (current.drama.cover.isEmpty ||
            _coverIsDriveScrape(current.drama.cover)) &&
        record.cover.isNotEmpty;
    final needsTitle = titleBad && record.title.isNotEmpty;
    if (!needsCover && !needsTitle) return;
    final patch = Drama(
      id: current.drama.id,
      source: current.drama.source,
      title: needsTitle ? record.title : '',
      cover: needsCover ? record.cover : '',
    );
    setState(() {
      if (needsCover) _driveScrapeCoverUrl = '';
      _detail = current.withDrama(current.drama.merge(patch));
    });
  }

  /// 本页作品的番号（磁力链用）：统一 extractAvId 优先，
  /// 提不出时走磁力兜底提取（CWPBD-07 两位数字类与
  /// Tokyo-hot n 号，见 actress_magnet_enrich 的
  /// magnetWorkCode）——否则用户截图点名的 CWPBD-07 磁力
  /// 行根本不会出现。
  String? _magnetWorkAvId(Drama drama) {
    final byUnified = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (byUnified != null && byUnified.isNotEmpty) return byUnified;
    final vodId = drama.id.startsWith('whoslocal:')
        ? drama.id.substring('whoslocal:'.length)
        : drama.id;
    return magnetWorkCode(
      vodId: vodId,
      title: drama.title,
      rawCode: drama.tags.isNotEmpty ? drama.tags.first : '',
    );
  }

  /// 本地库磁力装载（2026-11-29 磁力三腿接通）：按番号把这
  /// 部作品在已导入库里自带的磁力地址捞出来（同番号主库行
  /// 与磁力行都算），非空就出「磁力」线路行并汇入 115 自动
  /// 离线候选。没导入库/查不到整路静默跳过；代次守卫同其
  /// 他补充链。不挡开页（后台补充链一员）。
  Future<void> _loadLocalMagnets(Drama drama, int generation) async {
    final avId = _magnetWorkAvId(drama);
    if (avId == null || avId.isEmpty) return;
    List<String> urls;
    try {
      urls = await (widget.localMagnetLoader ?? localMagnetUrlsForCode)(avId);
    } catch (_) {
      urls = const [];
    }
    if (!mounted || generation != _generation) return;
    if (urls.isEmpty) {
      // 本地库没磁力：转在线补位（磁力站按番号查，见
      // _loadWebMagnets），本地这路到此为止。
      unawaited(_loadWebMagnets(drama, generation));
      return;
    }
    final p2pReady = await magnetEngineReady();
    if (!mounted || generation != _generation) return;
    setState(() {
      _localMagnets = urls;
      _p2pLineAvailable = p2pReady;
    });
    // 播前预热（2026-11-30）：本地磁力线已到齐且引擎可用，
    // 先把引擎进程拉起来，用户点磁力行时不再等冷启。
    if (p2pReady) prewarmMagnetEngine();
    // 本地磁力到齐后 115 自动离线才有提交对象；JavDB 磁力
    // 还没到时先由 _startPan115 的检查点放行（见
    // _maybeSubmitPan115 的 _pan115Checked 守卫）。
    await _maybeSubmitPan115(avId, generation);
  }

  /// 在线磁力补位装载（2026-11-30）：只在本地库没磁力时由
  /// _loadLocalMagnets 转入——按番号去磁力站（名单见
  /// magnet_web_sources）现查，查到出在线补位区并汇入 115
  /// 自动离线候选；查不到整区不出现。补位服务自带落盘缓
  /// 存与失败重试下限，不每次重查；全程不挡开页（后台补
  /// 充链一员），代次守卫同其他补充链。
  Future<void> _loadWebMagnets(Drama drama, int generation) async {
    final avId = _magnetWorkAvId(drama);
    if (avId == null || avId.isEmpty) return;
    List<MagnetWebHit> hits;
    try {
      hits = await (widget.webMagnetLoader ??
          WebMagnetSupplement.instance.resolveOnOpen)(avId);
    } catch (_) {
      hits = const [];
    }
    if (!mounted || generation != _generation || hits.isEmpty) return;
    final p2pReady = await magnetEngineReady();
    if (!mounted || generation != _generation) return;
    setState(() {
      _webMagnets = hits;
      _p2pLineAvailable = p2pReady;
    });
    if (p2pReady) prewarmMagnetEngine();
    // 在线磁力到齐后 115 自动离线才有提交对象（口径同本地
    // /JavDB 磁力）。
    await _maybeSubmitPan115(avId, generation);
  }

  /// 115 区启动（2026-11-26）：与 JavDB 补充同一处后台链。
  /// 未登录只出一行提示、不提交不报错；网盘已存该番号文件
  /// 直接出播放行；有同番号/同 hash 的离线任务在跑就显示
  /// 进度并轮询，下完转播放行；都没有时置 _pan115Checked，
  /// 等磁力到齐由 _maybeSubmitPan115 自动提交一次。没磁力
  /// 也没文件时整区不显示。全程不挡页、不弹窗、不跳网盘页。
  Future<void> _startPan115(Drama drama, int generation) async {
    final gateway = widget.pan115Gateway;
    if (gateway == null || _pan115Started) return;
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return;
    _pan115Started = true;
    try {
      if (!await gateway.isLoggedIn()) {
        if (!mounted || generation != _generation) return;
        setState(() => _pan115LoginHint = true);
        return;
      }
      final file = await gateway
          .findFileByCode(avId)
          .timeout(const Duration(seconds: 20), onTimeout: () => null);
      if (!mounted || generation != _generation) return;
      if (file != null) {
        setState(() => _pan115File = file);
        return;
      }
      final task = await _pan115TaskFor(gateway, avId);
      if (!mounted || generation != _generation) return;
      if (task != null && !task.done) {
        setState(() {
          _pan115Submitted = true;
          _pan115Percent = task.percent;
        });
        _startPan115Polling(avId, generation);
        return;
      }
      _pan115Checked = true;
      await _maybeSubmitPan115(avId, generation);
    } catch (_) {
      // 115 链任何失败都只让本区不显示，不挡详情页。
    }
  }

  /// 在离线任务里找这部作品的任务：磁力 hash 命中或任务名
  /// 含番号（归一化）任一成立。找不到回 null。
  Future<Pan115OfflineTask?> _pan115TaskFor(
    Pan115Gateway gateway,
    String avId,
  ) async {
    final tasks = await gateway
        .listOfflineTasks()
        .timeout(
          const Duration(seconds: 15),
          onTimeout: () => const <Pan115OfflineTask>[],
        );
    final key = pan115CodeKeyOf(avId);
    final hashes = {
      for (final magnet in _javdbMagnets) pan115InfoHashOf(magnet.url),
      // 本地库磁力（2026-11-29 接通）也算同一部的任务来源。
      for (final magnet in _localMagnets) pan115InfoHashOf(magnet),
      // 在线补位磁力（2026-11-30）同理。
      for (final hit in _webMagnets) pan115InfoHashOf(hit.link.url),
      // 站方详情磁力（2026-12-01）同理：经它提交的离线任务
      // 要能被本页认回来跟随进度。
      for (final magnet in _stationMagnets) pan115InfoHashOf(magnet.url),
    }..remove('');
    for (final task in tasks) {
      if (task.infoHash.isNotEmpty && hashes.contains(task.infoHash)) {
        return task;
      }
      if (key.isNotEmpty && pan115CodeKeyOf(task.name).contains(key)) {
        return task;
      }
    }
    return null;
  }

  /// 自动离线提交（用户「磁力自动离线 115」口径）：只在
  /// _startPan115 确认过「已登录、网盘无此文件、无在跑任务」
  /// 后、且本页已有 JavDB 磁力时提交排名第一条（movieMagnets
  /// 已照 jar 版 rankMagnets 排序去重，第一条即第一名）。
  /// 去重三道：
  /// ①本地已提交记录里有同 hash 不再提交（转入进度跟随）；
  /// ②提交前再查任务列表，同 hash 在列不提交；③网盘已有
  /// 文件不提交（_startPan115 已查、提交前再兜一次）。
  /// 提交成功记本地记录、页面明示「已提交 115 离线」并
  /// 轮询进度；失败整区回落不显示，不报错不弹窗。
  Future<void> _maybeSubmitPan115(String avId, int generation) async {
    final gateway = widget.pan115Gateway;
    if (gateway == null || !_pan115Checked) return;
    if (_pan115File != null || _pan115Submitted) return;
    // 提交对象：作品自己库里的磁力优先（2026-11-29 磁力三
    // 腿接通），没有才用 JavDB 磁力，再没有用磁力站在线补
    // 位的（2026-11-30）。
    final candidates = _localMagnets.isNotEmpty
        ? _localMagnets
        : _javdbMagnets.isNotEmpty
        ? [for (final magnet in _javdbMagnets) magnet.url]
        : _webMagnets.isNotEmpty
        ? [for (final hit in _webMagnets) hit.link.url]
        : [for (final magnet in _stationMagnets) magnet.url];
    if (candidates.isEmpty) return;
    try {
      final magnetUrl = candidates.first;
      final hash = pan115InfoHashOf(magnetUrl);
      if (await gateway.findFileByCode(avId) != null) return;
      final submitted = await gateway.submittedHashes();
      if (hash.isNotEmpty && submitted.contains(hash)) {
        await _followPan115Task(gateway, avId, generation);
        return;
      }
      final existing = await _pan115TaskFor(gateway, avId);
      if (existing != null) {
        if (!existing.done) {
          await _followPan115Task(gateway, avId, generation);
        }
        return;
      }
      final ok = await gateway
          .submitOffline(magnetUrl)
          .timeout(const Duration(seconds: 15), onTimeout: () => false);
      if (!ok) return;
      await gateway.recordSubmitted(hash);
      if (!mounted || generation != _generation) return;
      setState(() {
        _pan115Submitted = true;
        _pan115Percent = null;
      });
      _startPan115Polling(avId, generation);
    } catch (_) {
      // 提交失败不提示、不挡页（磁力区仍可手动复制）。
    }
  }

  /// 转入进度跟随：显示已提交与当前进度并开始轮询。
  Future<void> _followPan115Task(
    Pan115Gateway gateway,
    String avId,
    int generation,
  ) async {
    final task = await _pan115TaskFor(gateway, avId);
    if (!mounted || generation != _generation) return;
    setState(() {
      _pan115Submitted = true;
      _pan115Percent = task?.percent;
    });
    _startPan115Polling(avId, generation);
  }

  void _startPan115Polling(String avId, int generation) {
    _pan115Timer?.cancel();
    _pan115Timer = Timer.periodic(const Duration(seconds: 10), (_) {
      unawaited(_pollPan115(avId, generation));
    });
  }

  /// 轮询：文件出现（下载完成）即转播放行并停轮询；还在
  /// 跑就刷新进度。失败下轮再来，不提示。
  Future<void> _pollPan115(String avId, int generation) async {
    final gateway = widget.pan115Gateway;
    if (gateway == null) return;
    try {
      final file = await gateway
          .findFileByCode(avId)
          .timeout(const Duration(seconds: 20), onTimeout: () => null);
      if (!mounted || generation != _generation) return;
      if (file != null) {
        _pan115Timer?.cancel();
        setState(() {
          _pan115File = file;
          _pan115Submitted = false;
          _pan115Percent = null;
        });
        return;
      }
      final task = await _pan115TaskFor(gateway, avId);
      if (!mounted || generation != _generation) return;
      if (task != null) {
        setState(() => _pan115Percent = task.percent);
      }
    } catch (_) {
      // 轮询失败不提示。
    }
  }

  /// 115 播放：取直链后在本页直达正式播放器（与在线线路
  /// 同一条 pushPlayer 路径），不跳网盘页找文件（2026-11-26
  /// 用户令）。
  Future<void> _playPan115Line() async {
    final gateway = widget.pan115Gateway;
    final file = _pan115File;
    if (gateway == null || file == null) return;
    final link = await gateway.directLink(file);
    if (link == null || !mounted) return;
    final drama = widget.drama;
    final detail = DramaDetail(
      Drama(
        id: 'pan115:${file.id}',
        source: 'pan115',
        sourceId: file.id,
        title: drama.title,
        cover: drama.cover,
        tags: drama.tags,
      ),
      [
        Episode({
          'id': link.url,
          'title': '正片',
          'direct': true,
          'headers': link.headers,
        }, 1),
      ],
    );
    await _pushDirectDetail(detail);
  }

  /// 直达详情推正式播放器（115 已存文件专用）：解析/嗅探
  /// 只负责取链，地址连请求头递给正式播放器（pushPlayer），
  /// 不在网页里播（2026-11-26 16:59 令）。原是在线线路区
  /// 点播的帮手，名单隐藏后在线线路改走后台自动链接入，
  /// 这里只剩 115 直达一个调用方；播成功照旧记线路缓存
  /// （见 _recordLineSuccess）。
  Future<void> _pushDirectDetail(DramaDetail detail) async {
    _frameService.cancel();
    // 直达详情的 drama.id 是临时拼的（pan115:<文件>/pan115:magnet:…），
    // 断点按宿主作品存读：作用域传宿主、起播位置也按宿主查，
    // 否则存了读不回（旧病）。
    final hostScope = resumeScopeId(widget.drama.source, widget.drama.id);
    await pushPlayer<void>(
      context,
      detail: detail,
      initialIndex: 0,
      initialPosition: widget.store.resumeStartForScope(hostScope, 1),
      resumeScopeId: hostScope,
      repository: widget.repository,
      store: widget.store,
      queue: widget.queue,
      onPlaybackStarted: (_, plan, startedIndex) {
        _recordLineSuccess(
          sourceId: detail.drama.source,
          lineDetail: detail,
          episodeIndex: startedIndex,
          playedUrl: plan.url,
        );
        // 115 直达也是真起播：宿主作品剧照仍空时照样截帧补。
        unawaited(_maybeCaptureFrameStills(plan));
      },
    );
    if (mounted) {
      setState(() {});
    }
  }

  /// 海报点按（2026-11-26 直达口径）：115 已存该番号文件
  /// 时优先落 115 线路（20:10 起播口径：115 正常优先），
  /// 否则播当前详情线路（竞速赢家/库线路已在详情里），都
  /// 在本页直达播放器、不跳别页；115 还在下载中时照 jar
  /// 版 waitPlayable 等不完的口径给百分比提示，不硬播、
  /// 过会儿再点即秒开。
  void _playFromPoster(int resumeIndex) {
    final episodes = _detail?.episodes ?? const <Episode>[];
    if (_pan115File != null) {
      unawaited(_playPan115Line());
    } else if (episodes.isNotEmpty) {
      _play(resumeIndex, resume: true);
    } else if (_playableMagnetUrls.isNotEmpty && !_pan115Submitted) {
      // 磁力作品没有站方集数：海报点按直接走磁力线路
      // （P2P 直连/115 离线，见 _playMagnetUrls；本地库磁
      // 力优先、没有时 JavDB 补的磁力）。
      unawaited(_playMagnetUrls(_playableMagnetUrls));
    } else if (_codeLinePhase == _CodeLinePhase.searching) {
      // 还在后台找线：第一条验活的最快线一到就自动接入
      // 开播（见 _attachCodeLines），点按只给一句状态。
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('正在找最快的线路…')),
      );
    } else if (_codeLinePhase == _CodeLinePhase.none ||
        _codeLinePhase == _CodeLinePhase.failed) {
      // 全灭后点海报 = 再搜一轮（状态区面板的重试走整页
      // 重载，这里只重跑搜线备线一轮，轻得多）。
      setState(() {
        _codeLineAttachStarted = false;
        _codeLinePhase = _CodeLinePhase.idle;
        _codeLineAnyAnswered = false;
        _codeLineChainDone = false;
        _codeLineOnlineDone = false;
      });
      unawaited(_attachCodeLines(widget.drama, _generation));
    } else if (_pan115Submitted) {
      _showPan115WaitHint();
    }
  }

  /// 115 下载中点按提示（照 jar 版等不完的回话）：带当前
  /// 百分比，明示过 1~2 分钟再点就是秒开。
  void _showPan115WaitHint() {
    final percent = _pan115Percent;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          percent == null
              ? '正在存到 115，过 1~2 分钟再点一次就是秒开'
              : '正在存到 115（已 ${(percent * 100).round()}%），'
                    '过 1~2 分钟再点一次就是秒开',
        ),
      ),
    );
  }

  Future<void> _loadTmdb(Drama drama) async {
    final config = await TmdbConfig.load();
    if (!mounted) return;
    // 不再以“填了 key”设门：没 key 时刮削链直接走不要 key 的公开源。
    setState(() => _tmdbConfig = config);
    try {
      final meta = await TmdbService.instance.fetchMetadata(
        title: drama.title,
        year: yearFromText(drama.onlineDate),
        typeHint: tmdbMediaTypeHint(drama.category, drama.title),
        config: config,
      );
      if (!mounted) return;
      setState(() => _tmdb = meta);
    } catch (_) {
      // TMDB 拉不到只影响海报/剧情补充，详情页照常显示站源内容。
    }
  }

  Drama _tmdbPosterDrama(Drama drama) {
    final poster = _tmdb?.posterUrl(_tmdbConfig) ?? '';
    if (poster.isEmpty) return drama;
    return _dramaWithCover(drama, poster);
  }

  /// 推荐视频：取本站同分类第一页，同分类优先、凑不满 6 个时用本站
  /// 首页补齐，排除当前这部；取不到数据时该区隐藏。代次守卫：换片后
  /// 旧请求结果不再写回。
  Future<void> _loadRecommended(Drama drama, int generation) async {
    var picked = <Drama>[];
    try {
      var categoryId = '';
      var menus = <CatalogCategory>[];
      try {
        menus = await widget.repository.categories(drama.source);
        final want = categoryName(drama.category);
        for (final menu in menus) {
          if (menu.id.isNotEmpty && categoryName(menu.name) == want) {
            categoryId = menu.id;
            break;
          }
        }
      } catch (_) {
        // 分类表拿不到就按全部取，不让推荐区空着。
      }
      final seen = <String>{drama.id};
      final first = await widget.repository.catalog(
        drama.source,
        category: categoryId,
        page: 1,
      );
      picked = [
        for (final item in first.items)
          if (seen.add(item.id)) item,
      ];
      if (picked.length < 6 && categoryId.isNotEmpty) {
        final fallback = await widget.repository.catalog(drama.source, page: 1);
        for (final item in fallback.items) {
          if (picked.length >= 6) break;
          if (seen.add(item.id)) picked.add(item);
        }
      }
      // 2026-11-24 推荐区修回来：分类匹配不到时（如潮流“成人影片”
      // 不在导航里）第一轮 category='' 对部分蜘蛛回空，之前到此
      // 就认空、推荐区直接消失。仍空时用导航第一个分类再补一轮，
      // 再空才认空。
      if (picked.isEmpty && menus.isNotEmpty) {
        final firstMenu = menus.firstWhere(
          (menu) => menu.id.isNotEmpty && menu.id != categoryId,
          orElse: () => menus.first,
        );
        if (firstMenu.id.isNotEmpty && firstMenu.id != categoryId) {
          final fallback = await widget.repository.catalog(
            drama.source,
            category: firstMenu.id,
            page: 1,
          );
          for (final item in fallback.items) {
            if (picked.length >= 6) break;
            if (seen.add(item.id)) picked.add(item);
          }
        }
      }
      picked = picked.take(6).toList();
    } catch (_) {
      picked = const [];
    }
    if (!mounted ||
        generation != _generation ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    setState(() => _recommended = picked);
  }

  /// 是否文件夹详情：kind/folderId 是 py 侧的 folder 信号；jar 侧
  /// 的 folder 只在 vod_tag 里（jar 详情把 vod_tag 拆进详情 drama
  /// 的 tags），所以 tags 含 'folder' 也算。已核对：jar_bridge 的
  /// detail 与 _vodToDrama 都把 vod_tag 写进 tags，vod_tag='folder'
  /// 的详情一定命中本判断，无需在详情解析处另补信号。
  bool _isFolderDrama(Drama drama) {
    if (drama.isFolder || drama.folderId.isNotEmpty) return true;
    for (final tag in drama.tags) {
      if (tag.trim().toLowerCase() == 'folder') return true;
    }
    for (final tag in _detail?.tags ?? const <DetailTag>[]) {
      if (tag.name.trim().toLowerCase() == 'folder') return true;
    }
    return false;
  }

  /// 文件夹目录的 category 参数：folderId 优先，否则取 drama.id；
  /// 蜘蛛内部会剥 `folder@` 前缀，两种 id 都应能走。
  /// 已核对浏览网格条目 id 形态：jar 站条目 id 即 vod_id（中继
  /// detail/category 共用的那一个），py 站条目 folderId 即 vodId。
  String _folderCategoryId(Drama drama) {
    var id = drama.folderId.isNotEmpty ? drama.folderId : drama.id;
    if (id.startsWith('folder@')) id = id.substring('folder@'.length);
    return id;
  }

  /// 文件夹作品目录：以 [_folderCategoryId] 调本站目录，分页累加。
  /// 首屏失败/回空时记 [_folderFailed]，界面退回选集 UI 并提示重试；
  /// 翻页失败只记 [_folderMoreFailed]，已有卡片保留、“加载更多”
  /// 按钮变重试。代次守卫：换片后旧请求结果不再写回。
  Future<void> _loadFolder({bool reset = false}) async {
    final drama = _detail?.drama ?? widget.drama;
    final generation = _generation;
    if (reset) {
      setState(() {
        _folderLoading = true;
        _folderFailed = false;
        _folderMoreFailed = false;
        _folderItems = const [];
        _folderPage = 1;
        _folderHasMore = false;
      });
    } else {
      if (_folderLoadingMore || !_folderHasMore) return;
      setState(() {
        _folderLoadingMore = true;
        _folderMoreFailed = false;
      });
    }
    final page = reset ? 1 : _folderPage + 1;
    try {
      final result = await widget.repository.catalog(
        drama.source,
        category: _folderCategoryId(drama),
        page: page,
      );
      if (!mounted ||
          generation != _generation ||
          _profileEpoch != widget.store.profileEpoch) {
        return;
      }
      setState(() {
        _folderItems = reset
            ? result.items
            : [..._folderItems, ...result.items];
        _folderHasMore = result.hasMore;
        _folderPage = page;
        _folderLoading = false;
        _folderLoadingMore = false;
        _folderMoreFailed = false;
        // 目录回空：退回选集 UI（_folderFailed 为真时不画网格）。
        _folderFailed = _folderItems.isEmpty;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _folderLoading = false;
        _folderLoadingMore = false;
        if (reset || _folderItems.isEmpty) {
          _folderFailed = true;
        } else {
          _folderMoreFailed = true;
        }
      });
    }
  }

  /// 相关剧集区站方数据：只对红果数字 id 的剧调相关接口；接口抛错
  /// 或无数据时留空，相关区回落标题规律。代次守卫同推荐区。
  Future<void> _loadSeriesApi(Drama drama, int generation) async {
    var works = const <HongguoRelatedWork>[];
    final seriesId = drama.source == SourceSite.hongguo.id
        ? hongguoNumericId(drama.id)
        : null;
    if (seriesId != null) {
      try {
        works = await HongguoCloudRecords(
          widget.repository,
        ).fetchRelated(seriesId);
      } catch (_) {
        works = const [];
      }
    }
    if (!mounted ||
        generation != _generation ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    setState(() => _apiRelated = works);
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _codeLineAttachStarted = false;
      _codeLineAttachedDetail = null;
      _codeLineFromCache = false;
      _preAttachEmptyDetail = null;
      _lineSuccessSources.clear();
      _appendedLineDetails.clear();
      _codeLinePhase = _CodeLinePhase.idle;
      _codeLineAnyAnswered = false;
      _codeLineChainDone = false;
      _codeLineOnlineDone = false;
      _codeLineSlowPending = 0;
      _preparedBackups.clear();
      _triedBackupSources.clear();
      _reservedJumpUsed = false;
      _codeLineProbeMs.clear();
      _lastStartedEpisodeIndex = 0;
      _pageAvId = '';
      _driveScrapeStillUrls.clear();
      _driveScrapeCoverUrl = '';
      _error = null;
      _recommended = const [];
      _codeMeta = null;
      _apiRelated = const [];
      _folderItems = const [];
      _folderLoading = false;
      _folderLoadingMore = false;
      _folderFailed = false;
      _folderMoreFailed = false;
      _folderHasMore = false;
      _folderPage = 1;
    });
    try {
      final fetched = await widget.repository.detail(widget.drama);
      if (!mounted ||
          generation != _generation ||
          _profileEpoch != widget.store.profileEpoch) {
        return;
      }
      final merged = widget.repository.catalogUpdates
          .current(widget.drama)
          .merge(fetched.drama);
      // 演员库点卡带进来的候选集数（数据库里存的直链）：站点详情取
      // 回是空的（该站未返回详情）时不要丢掉它——就用这条播，否则
      // 明明数据库里有地址也显示“暂时没有可播放的集数”。站点有
      // 集数时照旧用站点的。
      final initial = widget.initialDetail;
      final detail =
          fetched.episodes.isEmpty &&
              initial != null &&
              initial.episodes.isNotEmpty
          ? initial.withDrama(merged)
          : fetched.withDrama(merged);
      setState(() {
        _detail = detail;
        _loading = false;
        _episodePage =
            resumeEpisodeIndex(
              detail.episodes,
              widget.store.watched(merged.id),
            ) ~/
            episodePageSize;
      });
      widget.repository.catalogUpdates.publish(merged, retryCover: true);
      unawaited(_supplement(merged, generation));
      unawaited(_loadTmdb(merged));
      unawaited(_loadRecommended(merged, generation));
      unawaited(_loadSeriesApi(merged, generation));
      unawaited(_refreshCodeMeta(merged, generation));
      unawaited(_loadJavdbStills(merged, generation));
      unawaited(_loadJavdbExtras(merged, generation));
      unawaited(_loadLocalLibraryEntry(merged, generation));
      unawaited(_loadDriveScrapeImages(merged, generation));
      unawaited(_startPan115(merged, generation));
      unawaited(_loadLocalMagnets(merged, generation));
      unawaited(_enrichOpenedWork(merged, generation));
      unawaited(_attachCodeLines(merged, generation));
      if (_isFolderDrama(merged)) {
        unawaited(_loadFolder(reset: true));
      }
      await saveUserChange(context, () => widget.store.refreshDrama(merged));
      if (mounted &&
          generation == _generation &&
          _profileEpoch == widget.store.profileEpoch &&
          !_initialActionHandled &&
          detail.episodes.isNotEmpty) {
        _initialActionHandled = true;
        if (widget.resumeOnOpen) {
          unawaited(
            _play(
              resumeEpisodeIndex(
                detail.episodes,
                widget.store.watched(merged.id),
              ),
              resume: true,
            ),
          );
        } else if (widget.autoPlayOnOpen) {
          unawaited(
            _play(
              widget.autoPlayEpisodeIndex.clamp(0, detail.episodes.length - 1),
            ),
          );
        }
      }
    } catch (error) {
      if (!mounted || generation != _generation) {
        return;
      }
      // 2026-11-26：带了候选详情（initialDetail）且仓库详情抛
      // 错时落候选——演员库在线源（123AV/PH）没在仓库注册，
      // detail 必然抛错，但点卡时已经把详情与直链集备齐了，
      // 不该因为查不到站点就整页报错。集数回退口径与上面
      // “取回为空”分支一致；代码元数据照常后台补（演员行/
      // 信息卡靠它），其余补充链跳过（都要走仓库）。
      // JavDB 源例外：它是信息源、点开时本来就没有集数（线
      // 路靠跨站探活与在线线路区按番号自动搜），集数为空也
      // 落候选进页，不整页报错。
      final initial = widget.initialDetail;
      if (initial != null &&
          (initial.episodes.isNotEmpty || widget.drama.source == 'javdb')) {
        setState(() {
          _detail = initial.withDrama(widget.drama);
          _loading = false;
          _episodePage =
              resumeEpisodeIndex(
                initial.episodes,
                widget.store.watched(widget.drama.id),
              ) ~/
              episodePageSize;
        });
        unawaited(_refreshCodeMeta(widget.drama, generation));
        unawaited(_loadJavdbStills(widget.drama, generation));
        unawaited(_loadJavdbExtras(widget.drama, generation));
        unawaited(_loadLocalLibraryEntry(widget.drama, generation));
        unawaited(_loadDriveScrapeImages(widget.drama, generation));
        unawaited(_startPan115(widget.drama, generation));
        unawaited(_loadLocalMagnets(widget.drama, generation));
        unawaited(_enrichOpenedWork(widget.drama, generation));
        unawaited(_attachCodeLines(widget.drama, generation));
        return;
      }
      // 片库入口候选兜底（2026-11-28）：仓库详情抛错、又没有
      // 候选详情时，用点卡带来的条目自带字段（标题/封面/简介/
      // 分类/标签，都是站方搜索与列表的真数据）组装空集数候
      // 选进页，后台补充链（演员行/JavDB 补数/本地库反查/
      // 115 区）照常跑；选集区仍由 _error 出报错面板带重试，
      // 不假装本站取到了集数。
      setState(() {
        _detail = DramaDetail(widget.drama, const []);
        _error = error.toString();
        _loading = false;
      });
      widget.repository.catalogUpdates.publish(
        widget.repository.catalogUpdates.current(widget.drama),
        retryCover: true,
      );
      unawaited(_refreshCodeMeta(widget.drama, generation));
      unawaited(_loadJavdbStills(widget.drama, generation));
      unawaited(_loadJavdbExtras(widget.drama, generation));
      unawaited(_loadLocalLibraryEntry(widget.drama, generation));
      unawaited(_loadDriveScrapeImages(widget.drama, generation));
      unawaited(_startPan115(widget.drama, generation));
      unawaited(_loadLocalMagnets(widget.drama, generation));
      unawaited(_enrichOpenedWork(widget.drama, generation));
      unawaited(_attachCodeLines(widget.drama, generation));
    } finally {
      // 兜底：提前返回（画像切换、异常）也不能把 _loading 挂死——
      // 挂死后海报点按会被门控卡住，而选集数据明明已显示。
      // 被更新一代取代时不碰（新一代自己负责复位），已卸载时不碰。
      if (mounted && generation == _generation && _loading) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _supplement(Drama drama, int generation) async {
    try {
      // 成人内容先走大站刮削链（MissAV 打头、AVDB 殿后），刮不到
      // 再落回现有原链；非成人内容新链零请求直接返回 null。
      final adult = AdultScrapeService(repository: widget.repository);
      var fresh = await adult.enrich(
        drama,
        candidateSites: widget.store.visibleSources,
        siteVisible: widget.store.siteVisible,
      );
      fresh ??= await widget.repository.supplementMetadata(drama);
      if (!mounted ||
          generation != _generation ||
          fresh == null ||
          _detail == null) {
        return;
      }
      final updated = _detail!.drama.merge(fresh);
      setState(() {
        _detail = _detail!.withDrama(updated);
      });
      widget.repository.catalogUpdates.publish(updated);
      await saveUserChange(context, () => widget.store.refreshDrama(updated));
    } catch (_) {}
  }

  Future<void> _play(
    int index, {
    bool resume = false,
    bool fullscreen = false,
  }) async {
    final rawDetail = _detail;
    if (rawDetail == null ||
        index < 0 ||
        index >= rawDetail.episodes.length ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    // 播放优先：停掉后台取帧（取帧解析与播放解析共用序列号通道），
    // 关播后网格重建时再续取剩余的集。
    _frameService.cancel();
    final detail = _displayDetail(rawDetail);
    if (detail.episodes[index].vip &&
        detail.drama.source != SourceSite.dsd.id) {
      final accepted = await confirmAction(
        context,
        title: '这是一集 VIP 内容',
        message: '站源可能只提供试看或限制播放。',
        confirm: '尝试播放',
      );
      if (!accepted || !mounted) {
        return;
      }
    }
    final saved = widget.store.watched(detail.drama.id);
    // 记忆播放：点哪一集就按哪一集的断点续——先查分集断点（新口径
    // 的事实源），没有再回落旧的单条历史（存量数据）。已看完的集
    // 断点已清、历史也判 finished，都回 0 从头播。
    var position =
        saved?.episode == detail.episodes[index].number && !saved!.finished
        ? saved.position
        : 0.0;
    final resumePoint = widget.store.resumeStartFor(
      source: detail.drama.source,
      workId: detail.drama.id,
      episodeNumber: detail.episodes[index].number,
    );
    if (resumePoint > 0) position = resumePoint;
    if (!mounted || _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    if (selectedPlayer(widget.store) == AppPlayer.xigua) {
      await pushPlayer<void>(
        context,
        detail: detail,
        initialIndex: index,
        initialPosition: position,
        repository: widget.repository,
        store: widget.store,
        queue: widget.queue,
        startFullscreen: fullscreen,
        onPlaybackExhausted: widget.nextLineOnExhausted != null
            ? _onPushedPlayerExhausted
            : _isCacheAttachedDetail(rawDetail)
            ? _onPushedCacheLineExhausted
            : _codeLineAttachedDetail != null ||
                  _reservedLineServable ||
                  (_preparedBackups.isNotEmpty && rawDetail.episodes.length == 1)
            ? (context) => unawaited(
                _onAttachedLineExhausted(
                  pushed: true,
                  playerContext: context,
                ),
              )
            : null,
        onPlaybackStarted: (_, plan, startedIndex) =>
            _onMainLineStarted(plan, startedIndex),
      );
      if (mounted) {
        setState(() {});
      }
      return;
    }
    if (_embeddedIndex == index && _embeddedKey != null) {
      if (fullscreen && !_embeddedFullscreen) {
        setState(() => _embeddedFullscreen = true);
      }
      return;
    }
    setState(() {
      _embeddedIndex = index;
      _embeddedPosition = position;
      _embeddedKey = GlobalKey();
      _embeddedFullscreen = fullscreen;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _detailScroll.hasClients) {
        _detailScroll.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _hasAudioLine(DramaDetail detail) => detail.episodes.any(
    (episode) => (episode.raw['routes'] as List? ?? const []).isNotEmpty,
  );

  List<Episode> _displayEpisodes(DramaDetail detail) {
    if (!_audioLine) return detail.episodes;
    return detail.episodes.map((episode) {
      final routes = episode.raw['routes'] as List? ?? const [];
      if (routes.isEmpty) return episode;
      final raw = Map<String, dynamic>.from(episode.raw);
      raw['videoUrl'] = routes.first.toString();
      return Episode(raw, episode.number);
    }).toList();
  }

  DramaDetail _displayDetail(DramaDetail detail) {
    final displayed = _displayEpisodes(detail);
    if (identical(displayed, detail.episodes)) return detail;
    return detail.withEpisodes(displayed);
  }

  /// 跨站选线路起播：与本源线路同一条播放链（pushPlayer），
  /// 详情与集序号来自探活取回的对方站源详情。换线回调非空时
  /// （演员库点卡流程），播耗尽继续向回调要下一条线路。
  Future<void> _playCrossSite(DramaDetail detail, int index) async {
    if (index < 0 ||
        index >= detail.episodes.length ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    _frameService.cancel();
    await pushPlayer<void>(
      context,
      detail: detail,
      initialIndex: index,
      // 跨站线路的 detail 是对方站的：断点按宿主作品存读（集号按
      // 对方详情的集序对位），重开同一部时才查得回。
      resumeScopeId: resumeScopeId(widget.drama.source, widget.drama.id),
      repository: widget.repository,
      store: widget.store,
      queue: widget.queue,
      onPlaybackExhausted: widget.nextLineOnExhausted == null
          ? null
          : _onPushedPlayerExhausted,
      onRetryProbe: widget.onRetryProbe == null ? null : _onPlayerRetry,
      // 跨站选线路点播成功 → 这条搜线线路存缓存（链回调
      // 在场的演员库点卡流程不归这里：它的线路来源混着库
      // 线路，来源判不清，不许乱存）。
      onPlaybackStarted:
          widget.nextLineOnExhausted == null && widget.onRetryProbe == null
          ? (_, plan, startedIndex) => _recordLineSuccess(
              sourceId: detail.drama.source,
              lineDetail: detail,
              episodeIndex: startedIndex,
              playedUrl: plan.url,
            )
          : null,
    );
    if (mounted) {
      setState(() {});
    }
  }

  // ---------- 2026-12-02：显式播放源探测/线路区（对齐 moytv 详情页模式） ----------

  /// 跨站选线路区：带番号的片才显示，显式列出各站探测结果
  /// （查询中/找到 N 个版本/无此片/查询失败），点 found 行直接播。
  Widget _crossSiteSection(Drama drama) {
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return const SizedBox.shrink();
    return CrossSiteProbeSection(
      key: ValueKey('crosssite-$avId-${drama.source}-${drama.id}'),
      repository: widget.repository,
      store: widget.store,
      avId: avId,
      currentSourceId: drama.source,
      onPlayLine: _playCrossSite,
    );
  }

  /// 在线线路区：带番号的片自动按番号去 123AV/PH/AV01/Jable
  /// 搜线路、追加成可点行；与跨站区并行，互不阻塞。
  Widget _actressOnlineLinesSection(Drama drama) {
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return const SizedBox.shrink();
    return ActressOnlineLinesSection(
      key: ValueKey('actress-lines-$avId-${drama.source}-${drama.id}'),
      code: avId,
      onPlay: (detail) => unawaited(_playActressOnlineLine(detail)),
      sources: kActressLineSources,
      repository: widget.repository,
    );
  }

  /// 在线线路起播：解析/嗅探只负责取链，地址连请求头递给正式
  /// 播放器（pushPlayer），不在网页里播。
  Future<void> _playActressOnlineLine(DramaDetail detail) async {
    _frameService.cancel();
    await pushPlayer<void>(
      context,
      detail: detail,
      initialIndex: 0,
      repository: widget.repository,
      store: widget.store,
      queue: widget.queue,
    );
    if (mounted) setState(() {});
  }

  /// 内嵌播放耗尽：向换线回调要下一条线路，有就关内嵌、推新线
  /// 路的播放页；链耗尽时什么都不做，内嵌播放器原错误界面留着
  /// （不另弹提示，避免与播放器自身的错误提示打架）。
  Future<void> _onEmbeddedExhausted(BuildContext _) async {
    final nextLine = widget.nextLineOnExhausted;
    if (nextLine == null || !mounted) return;
    final next = await nextLine();
    if (!mounted || _profileEpoch != widget.store.profileEpoch) return;
    if (next == null) return;
    _closeEmbedded();
    await _playCrossSite(next.detail, next.episodeIndex);
  }

  /// 推出去的播放页耗尽：弹掉当前播放页，换链上下一条线路；链
  /// 耗尽时什么都不做，播放器原错误界面留着。
  Future<void> _onPushedPlayerExhausted(BuildContext playerContext) async {
    if (!mounted) return;
    final route = ModalRoute.of(playerContext);
    if (route == null || !route.isCurrent) return;
    final nextLine = widget.nextLineOnExhausted;
    if (nextLine == null) return;
    final next = await nextLine();
    if (!mounted || _profileEpoch != widget.store.profileEpoch) return;
    if (next == null) return;
    // 换线等待期间用户可能已手动退出：再验一次路由仍在最上层，
    // 且播放器 context 仍挂载。
    if (!route.isCurrent || !playerContext.mounted) return;
    Navigator.of(playerContext).pop();
    if (!mounted) return;
    await _playCrossSite(next.detail, next.episodeIndex);
  }

  /// 推出去的播放页重试：先让调用方把链 resetForRetry 重探一遍，
  /// 有新线就弹掉当前播放页、换新线播；重探无果返回 false，
  /// 播放器再原地重播同一集。
  Future<bool> _onPlayerRetry(BuildContext playerContext) async {
    if (!mounted) return false;
    final route = ModalRoute.of(playerContext);
    if (route == null || !route.isCurrent) return false;
    final retryProbe = widget.onRetryProbe;
    if (retryProbe == null) return false;
    final next = await retryProbe();
    if (!mounted || _profileEpoch != widget.store.profileEpoch) return false;
    if (next == null) return false;
    if (!route.isCurrent || !playerContext.mounted) return false;
    Navigator.of(playerContext).pop();
    if (!mounted) return false;
    await _playCrossSite(next.detail, next.episodeIndex);
    return true;
  }

  /// 跨站搜线备线与自动接入（2026-11-28 用户令三条：搜的
  /// 范围三摊一起、搜出来自动接入播放线路、接入后自动开
  /// 播；优先级定版：数据库有就播放数据库。2026-11-29 再
  /// 令：跨站名单整体隐藏、进详情页就后台搜线+测速备好、
  /// 点播秒开、最快的那条给播放器、播死按速度序自动换）。
  ///
  /// 触发：详情一落定就起跑（不等点播放），带番号的作品
  /// 都跑；全程异步，不堵页面渲染与库线路出画。分工：
  /// - 详情已有线路（数据库自带播放地址、含磁力线路，或
  ///   站方详情线路）→ 库线路第一优先照旧播；搜线只在后
  ///   台备选：候选按测速序存进 [_preparedBackups] 并登记
  ///   进线路缓存（recordPrepared，只记地址与测速、不冒
  ///   充播成功），播中库线路死了按速度序顶上；
  /// - 一条都没有 → 三摊搜线（竞速链 [ActressPlayChain]
  ///   跨站探活全部可见站＝本地站摊，AVDB/JavMenu/MemoJav/
  ///   MissAV 同站同蜘蛛也在其中；Dart 在线源摊 AV01/
  ///   Jable/123AV/PH 并发全收，含原先要手动点的懒查源；
  ///   慢源 javmenu/memojav 单独 150 秒长时限后台探）：候
  ///   选全部带实测耗时回来，按速度序——最快一条整份接入
  ///   主线路并自动开播（点播放前就备好＝秒播；还在搜时第
  ///   一条验活的最快线一到就接入开播，不等全家搜完），
  ///   其余按序追加进线路组当备选，慢源迟到照旧渐进追加；
  /// - 线路缓存（优先级第二）：无线路作品缓存命中直接摆
  ///   出来开播、不再先跑搜索；有库线路的作品缓存命中就
  ///   是现成备选，同样不再跑搜索；
  /// - 全探死什么都不改：无线路作品停在无线路态，状态区
  ///   只出一句人话（见 _episodeStatus），不再有逐家名单。
  Future<void> _attachCodeLines(Drama drama, int generation) async {
    if (_codeLineAttachStarted) return;
    // 演员库点卡流程自带换线链（nextLineOnExhausted /
    // onRetryProbe 在场）时线路归那条链管：它打开的详情页
    // 可能短暂空集数（库详情还在路上），那不是「没有线
    // 路」，本备线不许插手顶替（实测会把库里标题的详情换
    // 成站方详情）。纯 JavDB 作品/普通站作品不带这两个回
    // 调，不受影响。
    if (widget.nextLineOnExhausted != null || widget.onRetryProbe != null) {
      return;
    }
    final current = _detail;
    if (current == null) return;
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null || avId.isEmpty) return;
    _codeLineAttachStarted = true;
    _pageAvId = avId;
    unawaited(_loadReservedLine(avId, generation));
    final hasLines = current.episodes.isNotEmpty;
    // 线路缓存（优先级第二）：命中就用——无线路作品直接
    // 摆出来开播；有库线路的作品把缓存当现成备选（按缓
    // 存里的速度序）。两种情况都不再跑一遍搜索。
    final cached = await _readCachedLines(avId);
    if (!mounted || generation != _generation) return;
    if (cached.isNotEmpty) {
      if (!hasLines && _applyCachedLines(cached, generation)) {
        _codeLinePhase = _CodeLinePhase.found;
        return;
      }
      if (hasLines) {
        for (final line in cached) {
          if (line.episodes.isEmpty) continue;
          if (line.probeMs > 0) _codeLineProbeMs[line.sourceId] = line.probeMs;
          _preparedBackups.add(
            ActressPlayCandidate(
              detail: line.toDramaDetail(code: avId),
              episodeIndex: 0,
              probeMs: line.probeMs > 0 ? line.probeMs : null,
            ),
          );
        }
        _sortPreparedBackups();
        return;
      }
    }
    if (!mounted || generation != _generation) return;
    // 没缓存可用 → 后台三摊搜线。找线状态只对无线路作品
    // 有意义（状态区只在无线路时渲染）。
    if (!hasLines) {
      setState(() => _codeLinePhase = _CodeLinePhase.searching);
    }
    // 慢源后台探活与快源链、在线摊同时起跑、互不等待。
    unawaited(_probeSlowCodeLines(avId, generation));
    final onlineFuture = _probeOnlineLineCandidates(avId);
    unawaited(
      onlineFuture.then((result) {
        if (generation != _generation) return;
        _codeLineOnlineDone = true;
        if (result.answered) _codeLineAnyAnswered = true;
        _absorbPreparedCandidates(result.candidates, generation);
        _maybeSettleCodeLinePhase(generation);
      }),
    );
    // 竞速链：先取第一条验活候选（原口径），再在宽限窗内
    // 续取几条凑测速样本——最快的才接入，其余按序备选。
    final collected = <ActressPlayCandidate>[];
    final seenSources = <String>{};
    try {
      final chain =
          widget.codeLineChainBuilder?.call(avId) ??
          ActressPlayChain(
            repository: widget.repository,
            store: widget.store,
            avId: avId,
          );
      var candidate = await chain.nextPlayable(profileEpoch: _profileEpoch);
      if (candidate != null && seenSources.add(candidate.detail.drama.source)) {
        collected.add(candidate);
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (collected.length < 5) {
          candidate = await chain.nextPlayable(
            profileEpoch: _profileEpoch,
            shouldStop: () => DateTime.now().isAfter(deadline),
          );
          if (candidate == null) break;
          if (!seenSources.add(candidate.detail.drama.source)) break;
          collected.add(candidate);
        }
      }
      if (chain.probeAnswered) _codeLineAnyAnswered = true;
    } catch (_) {
      // 链整体抛错只当本摊无果，其余两摊照常。
    }
    _codeLineChainDone = true;
    if (!mounted || generation != _generation) return;
    if (collected.isNotEmpty) {
      _absorbPreparedCandidates(collected, generation);
    }
    _maybeSettleCodeLinePhase(generation);
  }

  /// 读回本页作品的预约线路（2026-11-30 预约切线）：存储
  /// 吞错，读不到当没预约；代际变了丢弃，不回写旧页。
  Future<void> _loadReservedLine(String avId, int generation) async {
    ReservedActressLine? reserved;
    try {
      reserved = await _lineReservation.reservationFor(avId);
    } catch (_) {
      reserved = null;
    }
    if (!mounted || generation != _generation) return;
    if (reserved?.sourceId == _reservedLine?.sourceId) {
      _reservedLine = reserved;
      return;
    }
    setState(() => _reservedLine = reserved);
  }

  /// 备选按测速序排好（测过的按耗时升序、没测过的垫底，
  /// 同档保持到达序）。
  void _sortPreparedBackups() {
    final indexed = [
      for (var i = 0; i < _preparedBackups.length; i++) (i, _preparedBackups[i]),
    ];
    indexed.sort((a, b) {
      final aMs = a.$2.probeMs ?? 1 << 62;
      final bMs = b.$2.probeMs ?? 1 << 62;
      if (aMs != bMs) return aMs.compareTo(bMs);
      return a.$1.compareTo(b.$1);
    });
    _preparedBackups
      ..clear()
      ..addAll([for (final row in indexed) row.$2]);
  }

  /// 搜线候选统一吸收口（三摊共用，按到达时的页面状态分
  /// 流；候选先按测速序排过）：
  /// - 还没接入过且详情仍无线路 → 最快一条接入主线路自
  ///   动开播，其余追加进线路组当备选；
  /// - 已接入 → 逐条追加进线路组（同源去重在
  ///   [_absorbSlowCodeLine] 里）；
  /// - 库线路在场（没接入过且详情有线路）→ 不动详情，候
  ///   选进备选列并登记进线路缓存备查（只记地址与测速）。
  void _absorbPreparedCandidates(
    List<ActressPlayCandidate> candidates,
    int generation,
  ) {
    if (!mounted || generation != _generation || candidates.isEmpty) return;
    if (_detail == null) return;
    final sorted = [...candidates];
    final indexed = [for (var i = 0; i < sorted.length; i++) (i, sorted[i])];
    indexed.sort((a, b) {
      final aMs = a.$2.probeMs ?? 1 << 62;
      final bMs = b.$2.probeMs ?? 1 << 62;
      if (aMs != bMs) return aMs.compareTo(bMs);
      return a.$1.compareTo(b.$1);
    });
    for (final row in indexed) {
      final candidate = row.$2;
      final sourceId = candidate.detail.drama.source;
      final probeMs = candidate.probeMs;
      if (probeMs != null && probeMs > 0) _codeLineProbeMs[sourceId] = probeMs;
      final attached = _codeLineAttachedDetail;
      final now = _detail;
      if (now == null) return;
      if (attached == null && now.episodes.isEmpty) {
        _applyCodeLineCandidate(candidate, generation);
      } else if (attached != null) {
        _absorbSlowCodeLine(sourceId, candidate, generation);
      } else {
        if (_preparedBackups.any(
          (row) => row.detail.drama.source == sourceId,
        )) {
          continue;
        }
        _preparedBackups.add(candidate);
        _recordPreparedLine(candidate);
        // 备选在播中才备好：刷一帧让内嵌播放器的耗尽回调
        // 挂上自动换线（回调是在建播放器时按当时备选状态
        // 定的）。
        if (_embeddedIndex != null && mounted) setState(() {});
      }
    }
    _sortPreparedBackups();
    if (_codeLineAttachedDetail != null &&
        _codeLinePhase == _CodeLinePhase.searching) {
      setState(() => _codeLinePhase = _CodeLinePhase.found);
    }
  }

  /// 备选线路登记进线路缓存（只记地址与测速、不冒充播成
  /// 功）：下次打开同作品，缓存里的速度序就是现成备选序。
  void _recordPreparedLine(ActressPlayCandidate candidate) {
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return;
    final sourceId = candidate.detail.drama.source;
    final line = cachedLineFromDetail(
      detail: candidate.detail,
      sourceId: sourceId,
      sourceLabel: _lineSourceLabel(sourceId),
      nowMs: DateTime.now().millisecondsSinceEpoch,
      probeMs: candidate.probeMs,
    );
    if (line.episodes.isEmpty) return;
    unawaited(_lineCache.recordPrepared(avId, line));
  }

  /// 找线阶段收尾：三摊都收工了、无线路作品仍没接入 →
  /// 按有没有来源应答定全灭文案（none 真没找到 / failed
  /// 搜索全失败）。接入成功由吸收口置 found，不走这里。
  void _maybeSettleCodeLinePhase(int generation) {
    if (!mounted || generation != _generation) return;
    if (_codeLinePhase != _CodeLinePhase.searching) return;
    if (_codeLineAttachedDetail != null) {
      setState(() => _codeLinePhase = _CodeLinePhase.found);
      return;
    }
    if (!_codeLineChainDone || !_codeLineOnlineDone || _codeLineSlowPending > 0) {
      return;
    }
    setState(() {
      _codeLinePhase = _codeLineAnyAnswered
          ? _CodeLinePhase.none
          : _CodeLinePhase.failed;
    });
  }

  /// 把一条验活可用的候选接入主线路并自动开播（快源链与
  /// 慢源后台探活共用落点）：接入前再验页面还在、代际没
  /// 变、详情仍无线路——搜线期间库线路/站线路到了就作废
  /// （库优先，搜出的线路只当备选）。落定的详情记进
  /// [_codeLineAttachedDetail] 供慢源迟到结果认亲追加。
  void _applyCodeLineCandidate(
    ActressPlayCandidate candidate,
    int generation, {
    bool fromCache = false,
  }) {
    if (!mounted || generation != _generation) return;
    final now = _detail;
    if (now == null || now.episodes.isNotEmpty) return;
    final found = candidate.detail;
    if (found.episodes.isEmpty) return;
    // 接入前的空详情留底：缓存线路失效回落时退回它重搜。
    _preAttachEmptyDetail = now;
    final attached = _mergedAttachDetail(now, found);
    setState(() {
      _detail = attached;
      _error = null;
    });
    _codeLineAttachedDetail = attached;
    _codeLineFromCache = fromCache;
    final index = candidate.episodeIndex.clamp(0, found.episodes.length - 1);
    unawaited(_play(index));
  }

  /// 接入详情的显示字段合并（搜线接入与备选顶上共用）：
  /// 线路与剧目身份用候选的，标题/简介/封面优先本页的
  /// （页面那份是库/站方详情的真值，候选只管线路）。
  DramaDetail _mergedAttachDetail(DramaDetail current, DramaDetail found) {
    final pageDrama = current.drama;
    final attachedDrama = Drama(
      id: found.drama.id,
      source: found.drama.source,
      sourceId: found.drama.sourceId,
      title: pageDrama.title.isNotEmpty ? pageDrama.title : found.drama.title,
      description: pageDrama.description,
      cover: pageDrama.cover.isNotEmpty ? pageDrama.cover : found.drama.cover,
      category: pageDrama.category,
      tags: [for (final tag in {...pageDrama.tags, ...found.drama.tags}) tag],
    );
    return found.withDrama(attachedDrama);
  }

  /// 备选顶上接入（播中换线落点）：当前线路已死，把备选
  /// 里最快的一条整份换成主线路开播——不要求当前详情无
  /// 线路（与搜线接入的差别只在触发时机），显示字段合并
  /// 同 [_mergedAttachDetail]。接入前的空详情留底只在还
  /// 没有时记（缓存回落要退回最初那份空详情）。
  void _attachPreparedCandidate(ActressPlayCandidate candidate) {
    final now = _detail;
    if (now == null) return;
    final found = candidate.detail;
    if (found.episodes.isEmpty) return;
    _preAttachEmptyDetail ??= DramaDetail(now.drama, const []);
    final attached = _mergedAttachDetail(now, found);
    setState(() {
      _detail = attached;
      _error = null;
    });
    _codeLineAttachedDetail = attached;
    _codeLineFromCache = false;
    final index = candidate.episodeIndex.clamp(0, found.episodes.length - 1);
    unawaited(_play(index));
  }

  /// 读线路缓存（吞错：读不到就当没有缓存）。
  Future<List<CachedActressLine>> _readCachedLines(String avId) async {
    try {
      return await _lineCache.linesFor(avId);
    } catch (_) {
      return const [];
    }
  }

  /// 缓存线路摆出来（2026-11-29）：最近成功的那家整份接
  /// 入主线路并自动开播（与搜线接入同一落点，只多一个
  /// fromCache 标记供失效回落认），其余各家按慢源追加的
  /// 同一条路追加进线路组（同源去重、不打断在播）。真摆
  /// 上了返回 true；页面已变/详情已有线路（库线路到了）
  /// 时作废返回 false，调用方继续走搜线。
  bool _applyCachedLines(List<CachedActressLine> lines, int generation) {
    if (!mounted || generation != _generation) return false;
    final now = _detail;
    if (now == null || now.episodes.isNotEmpty) return false;
    for (final line in lines) {
      if (line.episodes.isEmpty) continue;
      if (line.probeMs > 0) _codeLineProbeMs[line.sourceId] = line.probeMs;
      final candidate = ActressPlayCandidate(
        detail: line.toDramaDetail(code: _pageAvId),
        episodeIndex: 0,
        probeMs: line.probeMs > 0 ? line.probeMs : null,
      );
      if (_codeLineAttachedDetail == null) {
        _applyCodeLineCandidate(candidate, generation, fromCache: true);
      } else {
        _absorbSlowCodeLine(
          line.sourceId,
          candidate,
          generation,
          labelOverride: line.sourceLabel,
        );
      }
    }
    return _codeLineAttachedDetail != null;
  }

  /// 来源展示名：py 源/在线源表优先（搜线来源的准确名），
  /// 再已知站点表，最后回 id。
  String _lineSourceLabel(String sourceId) {
    for (final source in kActressPyLineSources) {
      if (source.id == sourceId) return source.label;
    }
    for (final source in kActressLineSources) {
      if (source.id == sourceId) return source.label;
    }
    if (SourceSite.isKnown(sourceId)) {
      final name = SourceSite.byId(sourceId).name;
      if (name.isNotEmpty) return name;
    }
    return sourceId;
  }

  /// 本页作品番号：接入时记下的优先，否则按当前详情现算。
  String? _currentAvId() {
    if (_pageAvId.isNotEmpty) return _pageAvId;
    final drama = _detail?.drama ?? widget.drama;
    return extractAvId(title: drama.title, id: drama.id, sourceId: drama.sourceId);
  }

  /// 搜到的线路真播起来了 → 整份存进线路缓存（2026-11-29
  /// 用户定版「播放成功要自动保存线路」）。保存时机钉死
  /// 在播放器的起播成功信号上：只是搜到、接入但没播成功
  /// 的不进这里，防把死线路存进去。episodeIndex/playedUrl
  /// 用来核对播的确实是这份线路里的集，核不上不存。
  void _recordLineSuccess({
    required String sourceId,
    required DramaDetail lineDetail,
    required int episodeIndex,
    required String playedUrl,
  }) {
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return;
    if (lineDetail.episodes.isEmpty) return;
    var matched =
        episodeIndex >= 0 && episodeIndex < lineDetail.episodes.length;
    if (!matched && playedUrl.isNotEmpty) {
      matched = lineDetail.episodes.any((episode) => episode.id == playedUrl);
    }
    if (!matched) return;
    _lineSuccessSources.add(sourceId);
    final line = cachedLineFromDetail(
      detail: lineDetail,
      sourceId: sourceId,
      sourceLabel: _lineSourceLabel(sourceId),
      nowMs: DateTime.now().millisecondsSinceEpoch,
      // 测速随成功一起落缓存：下次打开按上次最快序试。
      probeMs: _codeLineProbeMs[sourceId],
    );
    if (line.episodes.isEmpty) return;
    unawaited(_lineCache.recordSuccess(avId, line));
  }

  /// 本页主线路（_play/内嵌那条）的起播成功落点：只有当前
  /// 详情就是接入的搜线/缓存线路时才记缓存——页面自带的
  /// 数据库/站方线路播成功与缓存无关，绝不把库线路存成
  /// 搜线缓存。追加线路的集按它的来源整份存。
  void _onMainLineStarted(PlaybackPlan plan, int episodeIndex) {
    // 截帧补剧照（2026-11-30）：真起播了才截——剧照仍空才
    // 跑、本页同番号只试一次，全程静默不影响播放。
    unawaited(_maybeCaptureFrameStills(plan));
    // 起播集序号留底：播中耗尽换线时认死的是哪条线路块。
    _lastStartedEpisodeIndex = episodeIndex;
    final attached = _codeLineAttachedDetail;
    final now = _detail;
    if (attached == null || now == null) return;
    if (now.drama.id != attached.drama.id ||
        now.drama.source != attached.drama.source) {
      return;
    }
    if (episodeIndex < 0 || episodeIndex >= now.episodes.length) return;
    final marked = now.episodes[episodeIndex].raw['codeLineSource'] as String?;
    if (marked != null && marked.isNotEmpty && marked != now.drama.source) {
      final full = _appendedLineDetails[marked];
      if (full == null) return;
      _recordLineSuccess(
        sourceId: marked,
        lineDetail: full,
        episodeIndex: 0,
        playedUrl: plan.url,
      );
      return;
    }
    _recordLineSuccess(
      sourceId: now.drama.source,
      lineDetail: attached,
      episodeIndex: episodeIndex,
      playedUrl: plan.url,
    );
  }

  /// 当前要播的这份详情是不是缓存接入的那份（推出去的播
  /// 放页挂失效回调时认）。
  bool _isCacheAttachedDetail(DramaDetail detail) {
    final attached = _codeLineAttachedDetail;
    return _codeLineFromCache &&
        attached != null &&
        detail.drama.id == attached.drama.id &&
        detail.drama.source == attached.drama.source;
  }

  /// 缓存线路点播耗尽（错误界面已出）且这家在本页还没播
  /// 成功过 → 判定地址已死：删掉这家缓存、退回接入前的
  /// 空详情、重跑接入（先看缓存里还有没有别家，没有就真
  /// 搜线；搜到新的播成功后覆盖旧缓存）。主线路来源的失
  /// 败才整页回落；追加线路单家失败只删那家缓存（见
  /// _onEmbeddedCacheLineExhausted）。
  Future<void> _fallbackFromCachedLine({required String failedSource}) async {
    if (_cacheFallbackRunning || !mounted) return;
    if (!_codeLineFromCache) return;
    if (_lineSuccessSources.contains(failedSource)) return;
    _cacheFallbackRunning = true;
    try {
      final avId = _currentAvId();
      if (avId != null && avId.isNotEmpty) {
        await _lineCache.removeLine(avId, failedSource);
      }
      if (!mounted) return;
      _closeEmbedded();
      setState(() {
        _detail = _preAttachEmptyDetail ?? DramaDetail(widget.drama, const []);
        _codeLineAttachedDetail = null;
        _codeLineFromCache = false;
        _codeLineAttachStarted = false;
      });
      await _attachCodeLines(widget.drama, _generation);
    } finally {
      _cacheFallbackRunning = false;
    }
  }

  /// 内嵌播放耗尽（缓存线路在播时）：先按当前内嵌集判失
  /// 败来源——追加线路的集带 codeLineSource 标记，单家失
  /// 败只删那家缓存、不动正在用的主线路；主线路失败才整
  /// 页回落重搜。链回调在场时不归这里（走 _onEmbeddedExhausted）。
  Future<void> _onEmbeddedCacheLineExhausted(BuildContext _) async {
    if (!mounted || !_codeLineFromCache) return;
    final now = _detail;
    if (now == null) return;
    var failedSource = now.drama.source;
    final index = _embeddedIndex;
    if (index != null && index >= 0 && index < now.episodes.length) {
      final marked = now.episodes[index].raw['codeLineSource'] as String?;
      if (marked != null && marked.isNotEmpty) failedSource = marked;
    }
    if (failedSource != now.drama.source) {
      if (!_lineSuccessSources.contains(failedSource)) {
        final avId = _currentAvId();
        if (avId != null && avId.isNotEmpty) {
          await _lineCache.removeLine(avId, failedSource);
        }
      }
      return;
    }
    await _fallbackFromCachedLine(failedSource: failedSource);
  }

  /// 推出去的播放页里缓存线路耗尽：弹掉播放页再走缓存回
  /// 落。链回调在场时走 _onPushedPlayerExhausted，不归这里。
  Future<void> _onPushedCacheLineExhausted(BuildContext playerContext) async {
    if (!mounted) return;
    final route = ModalRoute.of(playerContext);
    if (route == null || !route.isCurrent) return;
    final now = _detail;
    if (now == null || !_codeLineFromCache) return;
    if (_lineSuccessSources.contains(now.drama.source)) return;
    Navigator.of(playerContext).pop();
    if (!mounted) return;
    await _fallbackFromCachedLine(failedSource: now.drama.source);
  }

  /// 播中自动换线（2026-11-29 用户令）：接入的搜线线路在
  /// 播耗尽、或库线路（单集番号作品）播死 → 不弹名单，按
  /// 速度序自动切下一条（见 [_switchToNextCodeLine]）；全
  /// 灭什么都不做，播放器原错误界面留着。缓存接入的线路
  /// 不走这里（走缓存失效回落删线重搜，见
  /// [_onEmbeddedCacheLineExhausted]）。
  Future<void> _onAttachedLineExhausted({
    required bool pushed,
    BuildContext? playerContext,
  }) async {
    if (!mounted) return;
    final currentIndex = pushed
        ? _lastStartedEpisodeIndex
        : (_embeddedIndex ?? _lastStartedEpisodeIndex);
    if (pushed) {
      final route = ModalRoute.of(playerContext!);
      if (route == null || !route.isCurrent) return;
      Navigator.of(playerContext).pop();
      if (!mounted) return;
      await _switchToNextCodeLine(currentIndex);
      return;
    }
    // 内嵌：先试切线，切中了才换播区；全灭什么都不做，
    // 播放器原错误界面留着（本函数头口径）。旧实现先关
    // 再切，全灭时播放器被无声关掉、错误界面跟着没了，
    // 与口径矛盾（2026-11-30 定性修复）。
    final beforeKey = _embeddedKey;
    final switched = await _switchToNextCodeLine(currentIndex);
    if (!switched || !mounted) return;
    if (_embeddedIndex != null && _embeddedKey == beforeKey) {
      // 切中了但目标恰与当前内嵌同位（备选顶上换了详情、
      // 集位相同）：_play 的同位守卫没有重开播放器，关掉
      // 按同位重开，确保播的是新线路而不是已死的那条。
      final target = _embeddedIndex!;
      _closeEmbedded();
      await _play(target);
    }
  }

  /// 预约线路此刻切得动吗：详情里有它的线路块、或备选列
  /// 里有它——耗尽回调的挂载条件按它定（预约在但这轮不
  /// 在池子里时不挂回调，播放器原错误界面照旧，不为切不
  /// 动的预约先把播放器关掉）。
  bool get _reservedLineServable {
    final reservedSource = _reservedLine?.sourceId ?? '';
    if (reservedSource.isEmpty) return false;
    final detail = _detail;
    if (detail != null) {
      for (var i = 0; i < detail.episodes.length; i++) {
        if (_episodeLineSource(detail, i) == reservedSource) return true;
      }
    }
    return _preparedBackups.any(
      (candidate) => candidate.detail.drama.source == reservedSource,
    );
  }

  /// 按速度序切下一条：先切当前详情里的下一条线路块（追
  /// 加线路已按测速序排在主线路之后），没有再拿备选列里
  /// 没试过的最快一条顶上接入；都试完就收工（全灭）。
  /// 返回 true 表示已切到一条新线路，false 表示全灭没切
  /// 动（调用方据此决定要不要动播放器，见耗尽回调口径）。
  /// 例外是预约线路（2026-11-30 用户令）：用户给这部作
  /// 品指定过备选时它排在速度序之前第一顺位——详情里有
  /// 它的线路块就直跳块首集，备选列里有就顶上接入；预约
  /// 没设、就是刚死的那条、已经试过、或这轮不在池子里，
  /// 都落回现行顺序，预约自身判死后也顺延回现行顺序。
  Future<bool> _switchToNextCodeLine(int fromIndex) async {
    if (!mounted) return false;
    final now = _detail;
    if (now == null || now.episodes.isEmpty) return false;
    final index = fromIndex.clamp(0, now.episodes.length - 1);
    final failedSource = _episodeLineSource(now, index);
    _triedBackupSources.add(failedSource);
    final reservedSource = _reservedLine?.sourceId ?? '';
    if (reservedSource.isNotEmpty &&
        reservedSource != failedSource &&
        !_triedBackupSources.contains(reservedSource)) {
      for (var i = 0; i < now.episodes.length; i++) {
        if (_episodeLineSource(now, i) == reservedSource) {
          _triedBackupSources.add(reservedSource);
          _reservedJumpUsed = true;
          await _play(i);
          return true;
        }
      }
      for (final candidate in _preparedBackups) {
        if (candidate.detail.drama.source != reservedSource) continue;
        _triedBackupSources.add(reservedSource);
        _reservedJumpUsed = true;
        _attachPreparedCandidate(candidate);
        return true;
      }
    }
    var next = index + 1;
    while (next < now.episodes.length &&
        _episodeLineSource(now, next) == failedSource) {
      next++;
    }
    if (next < now.episodes.length) {
      await _play(next);
      return true;
    }
    for (final candidate in _preparedBackups) {
      final sourceId = candidate.detail.drama.source;
      if (_triedBackupSources.contains(sourceId)) continue;
      _triedBackupSources.add(sourceId);
      _attachPreparedCandidate(candidate);
      return true;
    }
    // 收尾回头扫：本轮发生过预约跳线时，被越过的线路块
    // 还没试过——正序与备选列都空了才轮到它们，挨个试未
    // 试过的块首集，全试完才算真全灭。没跳过线（无预约
    // 或预约没命中）时走到这里前面的顺序已把能试的都试
    // 过，此段不触发，行为与改前逐字一致。
    if (_reservedJumpUsed) {
      for (var i = 0; i < now.episodes.length; i++) {
        final source = _episodeLineSource(now, i);
        if (source.isEmpty || _triedBackupSources.contains(source)) {
          continue;
        }
        _triedBackupSources.add(source);
        await _play(i);
        return true;
      }
    }
    return false;
  }

  /// 一集所属的线路来源：追加线路带 codeLineSource 标记，
  /// 没标记的是主线路块（详情自身来源）。
  String _episodeLineSource(DramaDetail detail, int index) {
    final marked = detail.episodes[index].raw['codeLineSource'] as String?;
    return marked != null && marked.isNotEmpty ? marked : detail.drama.source;
  }

  /// 慢源后台探活（渐进接入的慢半边）：慢源表里的每家各起
  /// 一路、并发慢慢等（单家总时限 [kActressSlowPyLineTimeout]），
  /// 回来一条处理一条，全程不阻塞快源接入与开播；探空/探
  /// 失败/超时一律静默收工（逐源状态不再上界面，见本批隐
  /// 藏名单口径）。迟到结果统一走 [_absorbPreparedCandidates]
  /// 按页面当时状态接入/追加/备选，页面退出后在吸收口按
  /// mounted/代际守卫丢弃，绝不回写已销毁的页面。
  Future<void> _probeSlowCodeLines(String avId, int generation) async {
    final injected = widget.codeLineSlowProbe;
    for (final source in kActressPyLineSources) {
      if (!actressIsSlowPyLineSource(source.id)) continue;
      _codeLineSlowPending++;
      unawaited(() async {
        ActressPlayCandidate? candidate;
        var answered = false;
        try {
          if (injected != null) {
            candidate = await injected(avId, source.id);
            // 注入探活（测试替身）跑完有候选才算应答；回
            // null 语义不明（没有/失败分不开），不置应答。
            answered = candidate != null;
          } else {
            final result = await _probeSlowPySource(avId, source);
            candidate = result.candidate;
            answered = result.answered;
          }
        } catch (_) {
          candidate = null;
        }
        // 代际已换（页面重载）时旧探活的计数不许污染新一
        // 轮：待探计数与应答标记只在本代内结算。
        if (generation != _generation) return;
        _codeLineSlowPending--;
        if (answered) _codeLineAnyAnswered = true;
        if (candidate != null) {
          _absorbPreparedCandidates([candidate], generation);
        }
        _maybeSettleCodeLinePhase(generation);
      }());
    }
  }

  /// 慢源真探：py 链三态探活的长时限版，命中组装成已解析
  /// 直链候选（形状与 [actressPyLineDetail] 一致：direct 集
  /// + 播放头，追加进任何一份接入详情都能走 direct 分支起
  /// 播，与接入详情的站源无关）。整段耗时就是这条线路的
  /// 测速值（慢源本来就慢，测出来自然排在备选尾部）。
  Future<({ActressPlayCandidate? candidate, bool answered})>
  _probeSlowPySource(String avId, ActressPyLineSource source) async {
    final watch = Stopwatch()..start();
    final (status, hit) = await actressPyLineProbe(
      repository: widget.repository,
      sourceId: source.id,
      code: avId,
      timeout: kActressSlowPyLineTimeout,
    );
    final answered = status != ActressPyLineProbeStatus.failed;
    if (status != ActressPyLineProbeStatus.found || hit == null) {
      return (candidate: null, answered: answered);
    }
    final detail = actressPyLineDetail(source: source, code: avId, hit: hit);
    return (
      candidate: ActressPlayCandidate(
        detail: detail,
        episodeIndex: 0,
        probeMs: watch.elapsedMilliseconds,
      ),
      answered: true,
    );
  }

  /// 慢源迟到结果的落点（渐进接入的后半段）：
  /// - 页面已退出/代际已变 → 直接丢弃，绝不回写；
  /// - 还没接入过且详情仍无线路 → 当第一条接入并自动开
  ///   播（快源全死时慢源顶上）；
  /// - 还没接入过但库线路/站线路已经到了 → 丢弃（库优
  ///   先判定不变，搜线链不顶替）；
  /// - 已接入且页面详情还是接入的那一份 → 把这条慢源线
  ///   路追加进已接入的线路组：同源去重（接入的本来就是
  ///   这家、或这家已经追加过，都不再重复追加），追加只
  ///   动集列表尾部、不打断正在播的集；
  /// - 已接入但详情已被换掉 → 丢弃。
  void _absorbSlowCodeLine(
    String sourceId,
    ActressPlayCandidate candidate,
    int generation, {
    String? labelOverride,
  }) {
    if (!mounted || generation != _generation) return;
    final now = _detail;
    if (now == null) return;
    final attached = _codeLineAttachedDetail;
    if (attached == null) {
      if (now.episodes.isNotEmpty) return;
      _applyCodeLineCandidate(candidate, generation);
      return;
    }
    if (now.drama.id != attached.drama.id ||
        now.drama.source != attached.drama.source) {
      return;
    }
    if (now.drama.source == sourceId) return;
    final already = now.episodes.any(
      (episode) => episode.raw['codeLineSource'] == sourceId,
    );
    if (already) return;
    final extra = candidate.detail.episodes;
    if (extra.isEmpty) return;
    // 整份候选留底：追加的集播成功时按整份存线路缓存。
    _appendedLineDetails[sourceId] = candidate.detail;
    final label =
        labelOverride ??
        kActressPyLineSources
            .firstWhere(
              (item) => item.id == sourceId,
              orElse: () => ActressPyLineSource(id: sourceId, label: sourceId),
            )
            .label;
    final base = now.episodes.length;
    final appended = <Episode>[
      for (var i = 0; i < extra.length; i++)
        Episode({
          ...extra[i].raw,
          'title': '$label ${extra[i].title}',
          'flag': label,
          'codeLineSource': sourceId,
        }, base + i + 1),
    ];
    setState(() {
      _detail = now.withEpisodes([...now.episodes, ...appended]);
    });
    _codeLineAttachedDetail = _detail;
  }

  /// Dart 在线源摊全收（2026-11-29 改口径）：按线路行序
  /// （AV01 接口路、Jable、123AV、PH）并发按番号搜 + 取
  /// 流，**全家都查**——含 Jable 这家原先在名单里要手动
  /// 点「点击查询」的懒查源，名单隐藏后一律后台自动查；
  /// 每家取到真直链的都组装成带测速的候选，调用方按速度
  /// 序接入/备选。answered = 有没有哪家的搜索真正跑通
  /// （回了结果，哪怕没命中）；全家抛错才算没应答，供全
  /// 灭文案分两态。
  Future<({List<ActressPlayCandidate> candidates, bool answered})>
  _probeOnlineLineCandidates(String avId) async {
    final injected = widget.codeLineOnlineProbe;
    if (injected != null) {
      // 注入探活（测试替身）代表整摊：抛错算没应答，跑完
      // （有果/无果）算应答。
      try {
        final single = await injected(avId);
        return (candidates: [?single], answered: true);
      } catch (_) {
        return (candidates: const <ActressPlayCandidate>[], answered: false);
      }
    }
    final client = ActressOnlineClient();
    final ordered = <ActressOnlineSource>[
      for (final id in kActressLineDisplayOrder)
        for (final source in kActressLineSources)
          if (source.id == id) source,
    ];
    final results = await Future.wait([
      for (final source in ordered)
        _probeOnlineSourceLine(source, avId, client),
    ]);
    return (
      candidates: [
        for (final result in results)
          if (result.candidate != null) result.candidate!,
      ],
      answered: results.any((result) => result.answered),
    );
  }

  /// 单家在线源探活：搜索跑通 = 应答（没命中也算）；搜索
  /// 抛错 = 没应答。命中后取流失败只丢候选不应答标记（搜
  /// 索本身是通的）。整段耗时（搜+取流）即测速值。
  Future<({ActressPlayCandidate? candidate, bool answered})>
  _probeOnlineSourceLine(
    ActressOnlineSource source,
    String avId,
    ActressOnlineClient client,
  ) async {
    final watch = Stopwatch()..start();
    final List<OnlineVideoCard> cards;
    try {
      cards = await source.fetchCards(
        primaryId: source.defaultPrimaryId,
        secondaryId: source.defaultSecondaryId,
        query: avId,
        page: 1,
        fetch: client.get,
        postJsonFetch: client.postJson,
      );
    } catch (_) {
      return (candidate: null, answered: false);
    }
    try {
      OnlineVideoCard? hit;
      for (final card in cards) {
        if (actressOnlineCardMatches(source: source, card: card, code: avId)) {
          hit = card;
          break;
        }
      }
      if (hit == null) return (candidate: null, answered: true);
      final play = await source.resolvePlay(hit, fetch: client.get);
      if (play.streamUrl.trim().isEmpty) {
        return (candidate: null, answered: true);
      }
      final built = actressOnlinePlayDetail(
        source: source,
        card: hit,
        play: play,
      );
      return (
        candidate: ActressPlayCandidate(
          detail: built.detail,
          episodeIndex: 0,
          probeMs: watch.elapsedMilliseconds,
        ),
        answered: true,
      );
    } catch (_) {
      return (candidate: null, answered: true);
    }
  }

  /// 评论排序切换（底部面板评论页签回调）：按已解析的 JavDB
  /// 作品 id 以新序重取一页评论；取数失败保留现列表，取回空
  /// 表照实换上（该序下没评论，页签随之消失，不拿旧序数据冒
  /// 充）。
  Future<void> _reloadJavdbReviews(String sort) async {
    if (sort == _javdbReviewsSort) return;
    final movieId = _javdbMovieId;
    setState(() => _javdbReviewsSort = sort);
    if (movieId.isEmpty) return;
    final generation = _generation;
    try {
      final reviews = await _javdbStillsClient
          .movieReviews(movieId, sort: sort)
          .timeout(const Duration(seconds: 6));
      if (!mounted || generation != _generation) return;
      setState(() => _javdbReviews = reviews);
    } catch (_) {
      // 重取失败不清空已有评论、不弹窗。
    }
  }

  /// 底部 JavDB 面板（2026-11-28 批次五，用户令照 AvPlay
  /// 详情页底部形态）：评论 / 相关清单，组件与取数服务只
  /// 有一套（JavdbDetailPanel + JavdbApiClient），演员库
  /// 作品与片库站点作品进的都是本页、同走这一处。无番号
  /// （extractAvId 取不到）整件不出现——普通影视在 JavDB
  /// 没有对应数据，不拿别的数据凑。
  /// 原「在线播放」页签（逐家线路名单）已按 2026-11-29
  /// 用户令整体隐藏：跨站搜线改走后台自动链（见
  /// [_attachCodeLines]），名单与「点击查询」不再上界面；
  /// 评论与清单都没数据时面板整件不出现。
  Widget _javdbDetailPanelSection(Drama drama) {
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId == null) return const SizedBox.shrink();
    if (_javdbReviews.isEmpty && _javdbRelatedLists.isEmpty) {
      return const SizedBox.shrink();
    }
    return JavdbDetailPanel(
      key: ValueKey('javdb-panel-$avId-${drama.source}-${drama.id}'),
      reviews: _javdbReviews,
      relatedLists: _javdbRelatedLists,
      reviewsSort: _javdbReviewsSort,
      onReviewsSortChanged: (sort) => unawaited(_reloadJavdbReviews(sort)),
      stillImage: _detailStillImage,
    );
  }

  void _closeEmbedded() {
    if (_embeddedIndex == null) return;
    setState(() {
      _embeddedIndex = null;
      _embeddedFullscreen = false;
      _embeddedKey = null;
    });
    // 内嵌播放时可能新截了帧，关播后刷新一次，网格卡立即换上帧图。
    unawaited(_loadFrameKeys());
  }

  /// 播过留帧：列出已缓存的帧键，网格卡按集合成员关系决定
  /// 显不显示帧图。缓存读失败时当作没有帧。
  Future<void> _loadFrameKeys() async {
    try {
      final keys = await EpisodeFrameCache.instance.warmUp();
      if (mounted) {
        setState(() => _frameKeys = keys);
      }
    } catch (_) {
      // 帧缓存不可用时卡片回落剧照/海报，不影响详情页。
    }
  }

  /// 内嵌播区：播放器 widget 的父链全程恒定（Column → LayoutBuilder
  /// → SizedBox → PlayerScreen），全屏切换只改 SizedBox 的高度，
  /// 不换父级、不重建播放区。以前全屏分支返回另一套 Scaffold，
  /// 播放器从 AspectRatio/SizedBox 挪到 Scaffold body 直下，
  /// 原生画面跟着重挂 → 有声无画；GlobalKey 只保 Dart 侧
  /// Element，不算保护。非全屏时视频按 16:9、非视频内容按 560
  /// 高；全屏时占满详情页体区高度，下面的滚动区自然剩 0 高。
  Widget? _embeddedArea(
    List<Episode> episodes, {
    required double fullscreenHeight,
  }) {
    if (_embeddedIndex == null || _detail == null) return null;
    final index = _embeddedIndex!.clamp(0, episodes.length - 1);
    final nonVideo = nonVideoKindOfEpisode(episodes[index]) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            height: _embeddedFullscreen
                ? fullscreenHeight
                : nonVideo
                ? 560
                : constraints.maxWidth * 9 / 16,
            width: double.infinity,
            child: _embeddedPlayer(),
          ),
        ),
      ],
    );
  }

  void _toggleEmbeddedFullscreen() {
    if (_embeddedIndex == null) return;
    setState(() => _embeddedFullscreen = !_embeddedFullscreen);
  }

  Widget _embeddedPlayer() {
    final detail = _displayDetail(_detail!);
    final index = _embeddedIndex!.clamp(0, detail.episodes.length - 1);
    return PlayerScreen(
      key: _embeddedKey,
      detail: detail,
      initialIndex: index,
      initialPosition: _embeddedPosition,
      repository: widget.repository,
      store: widget.store,
      embedded: true,
      embeddedFullscreen: _embeddedFullscreen,
      onEmbeddedClose: _closeEmbedded,
      onEmbeddedFullscreen: _toggleEmbeddedFullscreen,
      onEmbeddedIndexChanged: (value) {
        if (mounted) setState(() => _embeddedIndex = value);
      },
      // 耗尽落点：链回调在场走链换线；缓存接入的线路走缓
      // 存失效回落；搜线接入的线路与备好备选的单集库线路
      // 走按速度序自动换线；其余不挂（播放器原错误界面照
      // 旧）。
      onPlaybackExhausted: widget.nextLineOnExhausted != null
          ? _onEmbeddedExhausted
          : _codeLineFromCache
          ? _onEmbeddedCacheLineExhausted
          : _codeLineAttachedDetail != null ||
                _reservedLineServable ||
                (_preparedBackups.isNotEmpty &&
                    _detail != null &&
                    _detail!.episodes.length == 1)
          ? (_) => unawaited(_onAttachedLineExhausted(pushed: false))
          : null,
      // 起播成功落点：接入的搜线/缓存线路真播起来了才存
      // 缓存（见 _onMainLineStarted 的来源判定）。
      onPlaybackStarted: (_, plan, index) => _onMainLineStarted(plan, index),
      playerFactory: widget.playerFactory,
      videoBuilder: widget.videoBuilder,
    );
  }

  Future<void> _openSeriesDrama(Drama drama) async {
    if (_profileEpoch != widget.store.profileEpoch ||
        drama.id == (_detail?.drama.id ?? widget.drama.id)) {
      return;
    }
    final anchor = _detail?.drama ?? widget.drama;
    if (widget.store.following(anchor.id)?.seriesSeasons[drama.id]?.read ==
        false) {
      await saveUserChange(
        context,
        () => widget.store.markSeriesSeasonRead(anchor.id, drama.id),
      );
      if (!mounted) return;
    }
    await Navigator.of(context).pushReplacement(
      appPageRoute<void>(
        settings: const RouteSettings(name: 'detail'),
        builder: (_) => DetailScreen(
          drama: drama,
          repository: widget.repository,
          store: widget.store,
          pan115Gateway: widget.pan115Gateway,
        ),
      ),
    );
  }

  // _openPeerSource 切换到同一部剧在其它站源的副本继续播放。
  Future<void> _openPeerSource(Drama current, Drama peer) async {
    if (peer.id == current.id) return;
    final peers = <Drama>[
      current.withPeers(const []),
      ...current.peers.where((item) => item.id != peer.id),
    ];
    await Navigator.of(context).pushReplacement(
      appPageRoute<void>(
        settings: const RouteSettings(name: 'detail'),
        builder: (_) => DetailScreen(
          drama: peer.withPeers(peers),
          repository: widget.repository,
          store: widget.store,
          pan115Gateway: widget.pan115Gateway,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  // _sourceSwitcher 展示同一部剧在其它站源的副本，可一键切换播放源。
  Widget _sourceSwitcher(Drama drama) {
    if (drama.peers.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.swap_horiz_rounded, size: 15, color: colors.primary),
              const SizedBox(width: 6),
              Text(
                '切换播放源',
                style: TextStyle(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final peer in drama.peers)
                ActionChip(
                  key: ValueKey('peer-source-${peer.source}'),
                  avatar: Icon(
                    Icons.play_arrow_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  label: Text(
                    peer.episodes > 0
                        ? '${SourceSite.byId(peer.source).name} · ${peer.episodes} 集'
                        : SourceSite.byId(peer.source).name,
                  ),
                  onPressed: () => _openPeerSource(drama, peer),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final drama = _detail?.drama ?? widget.drama;
    final watched = widget.store.watched(drama.id);
    final episodes = _detail == null ? <Episode>[] : _displayEpisodes(_detail!);
    final resumeIndex = resumeEpisodeIndex(episodes, watched);
    // 文件夹详情且目录未失败时画作品卡片网格、不画选集区；目录失败
    // 或回空时退回选集 UI（_folderFailed 为真）并在选集区上方提示重试。
    final showFolder = _isFolderDrama(drama) && !_folderFailed;
    final television = AppLayout.isTelevision(context);
    // 源访问门禁已整体删除（2026-11-27 用户令「把门禁全删除」）：
    // 详情页不再有「当前用户无权访问」面板，任何来源的作品都照常
    // 出内容、照常可播。身份代际（profileEpoch）只用于切身份时
    // 让旧页数据失效，不再参与准入判断。
    // 内嵌全屏时顶栏连占位一起藏掉：只改 Scaffold 的 appBar 槽位，
    // body 的树位置不动，播区全程挂在同一条链上（见 _embeddedArea）。
    // 以前全屏分支直接返回另一套 Scaffold，把播放器从 Column 里的
    // AspectRatio 挪到 Scaffold body 直下，父级一变原生画面重挂 →
    // 有声无画；GlobalKey 只保 Dart 侧 Element，不算保护。
    final appBar = _embeddedFullscreen
        ? null
        : AppBar(
            // 内嵌播放器打开时只留播放器左上角的常驻返回钮（关播放器
            // 回海报），顶栏不重复画返回箭头；关闭后恢复顶栏返回。
            automaticallyImplyLeading: _embeddedIndex == null,
            toolbarHeight: television ? 64 : null,
            title: Text(drama.title, overflow: TextOverflow.ellipsis),
            actions: [
              RefreshAction(
                loading: _loading,
                tooltip: '更新剧集信息',
                onPressed: _load,
              ),
            ],
          );
    return PopScope(
      canPop: _embeddedIndex == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _embeddedIndex == null) {
          return;
        }
        if (_embeddedFullscreen) {
          _toggleEmbeddedFullscreen();
        } else {
          _closeEmbedded();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
          const SingleActivator(LogicalKeyboardKey.goBack): () =>
              Navigator.of(context).maybePop(),
        },
        child: Scaffold(
          backgroundColor: _embeddedFullscreen ? Colors.black : null,
          appBar: appBar,
          body: SafeArea(
            top: false,
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (television || constraints.maxWidth >= 960) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            // 内嵌全屏时左栏宽置 0（只改尺寸，不摘树）：
                            // 播区仍在右栏同一条链上，左栏内容不可见。
                            width: _embeddedFullscreen
                                ? 0
                                : (constraints.maxWidth * .34).clamp(
                                    250.0,
                                    360.0,
                                  ),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _overview(drama),
                                  _infoCard(drama),
                                  _stillsSection(drama),
                                  _descriptionSection(drama),
                                  _magnetSection(),
                                  _javdbDetailPanelSection(drama),
                                  _javdbMagnetSection(),
                                  _webMagnetSection(),
                                  _stationMagnetSection(),
                                  _pan115Section(),
                                  _localMagnetSection(),
                                  _tmdbEpisodeSection(),
                                  _seriesSection(drama),
                                  _javdbActorMoviesSection(),
                                  _relatedSection(drama),
                                ],
                              ),
                            ),
                          ),
                          if (!_embeddedFullscreen)
                            const VerticalDivider(width: 1),
                          Expanded(
                            child:
                                _loading || _error != null || episodes.isEmpty
                                ? _episodeStatus()
                                : showFolder
                                ? Column(
                                    children: [
                                      _folderHeader(),
                                      if (_folderLoading)
                                        const Expanded(
                                          child: Center(
                                            child:
                                                CircularProgressIndicator.adaptive(),
                                          ),
                                        )
                                      else
                                        Expanded(child: _folderGridView()),
                                      if (_folderHasMore || _folderMoreFailed)
                                        _folderLoadMore(),
                                    ],
                                  )
                                : Column(
                                    children: [
                                      if (_embeddedArea(
                                            episodes,
                                            fullscreenHeight:
                                                constraints.maxHeight,
                                          ) !=
                                          null)
                                        _embeddedArea(
                                          episodes,
                                          fullscreenHeight:
                                              constraints.maxHeight,
                                        )!,
                                      // 内嵌全屏时播区占满右栏高度，播区
                                      // 下面的选集区不画（只藏兄弟项，
                                      // 播区自己的父链不动）。
                                      if (!_embeddedFullscreen) ...[
                                        if (_isFolderDrama(drama) &&
                                            _folderFailed)
                                          _folderErrorBanner(episodes),
                                        _seriesSelector(drama),
                                        _lineSelector(),
                                        _lineReservationRow(),
                                        // 2026-11-24 用户令：只有一集时不画选集区。
                                        if (episodes.length > 1)
                                          Expanded(
                                            child: EpisodeBrowser(
                                              episodes: episodes,
                                              currentNumber: watched?.episode,
                                              autofocus: true,
                                              onSelected: (index) => _play(index),
                                            ),
                                          ),
                                      ],
                                    ],
                                  ),
                          ),
                        ],
                      );
                    }
                    final start = _episodePage * episodePageSize;
                    final visible = episodes
                        .skip(start)
                        .take(episodePageSize)
                        .toList();
                    final previews = episodePreviewData(
                      titles: [
                        for (final episode in episodes)
                          displayEpisodeTitle(episode.title, episode.number),
                      ],
                      tmdbEpisodes: _tmdb?.episodes ?? const [],
                      config: _tmdbConfig,
                      tmdbPosterUrl: _tmdb?.posterUrl(_tmdbConfig) ?? '',
                      dramaCover: drama.cover,
                    );
                    final showEpisodes = _episodesExpanded;
                    // 文件夹网格列数与卡宽：与推荐区同一套算法
                    // （150 宽一列、2–6 列），窄屏网格与宽屏网格共用。
                    final folderColumns = (constraints.maxWidth / 150)
                        .floor()
                        .clamp(2, 6);
                    final folderTileWidth =
                        (constraints.maxWidth - 40 - (folderColumns - 1) * 10) /
                        folderColumns;
                    // 内嵌播放器固定在滚动视图之上：以前它是滚动视图
                    // 里的第一个 sliver，上下滑时跟着内容滑走。现在把
                    // 它移出滚动视图、放固定头区（与宽屏/TV 双栏布局
                    // 同款，那边播放器本就在 Column 头区不随滚动走）；
                    // 滚动只动下面的 CustomScrollView，播放器 widget
                    // 与其 GlobalKey 不受滚动影响、不重建、不重播。
                    // 未开播时海报仍是滚动视图第一项，照常随内容滑走。
                    final embedded = _embeddedArea(
                      episodes,
                      fullscreenHeight: constraints.maxHeight,
                    );
                    return Column(
                      children: [
                        ?embedded,
                        Expanded(
                          // 键要稳：开播/关播时头区出现或消失，滚动区
                          // 靠键在 Column 子项里对上号，滚动位置不丢。
                          key: const ValueKey('detail-scroll-area'),
                          child: CustomScrollView(
                            controller: _detailScroll,
                            slivers: [
                              if (embedded == null)
                                SliverToBoxAdapter(
                                  child: _hero(
                                    drama,
                                    // 海报点按只认“有可播的集”：重载/刷新中的
                                    // 瞬时加载态不许卡死海报播放入口（与已删
                                    // 底部钮的行为一致，_play 自带空详情守卫）。
                                    // 演员库作品一部集数都没有但 115 已存该
                                    // 番号文件时也放行，点按落 115 线路直达
                                    // 播放器；115 下载中也放行，点按给百分
                                    // 比提示（_playFromPoster）。
                                    ready:
                                        episodes.isNotEmpty ||
                                        _pan115File != null ||
                                        _pan115Submitted,
                                    resumeIndex: resumeIndex,
                                  ),
                                ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    12,
                                    20,
                                    8,
                                  ),
                                  child: _overview(drama),
                                ),
                              ),
                              SliverToBoxAdapter(child: _infoCard(drama)),
                              SliverToBoxAdapter(
                                child: _stillsSection(drama),
                              ),
                              if (_loading ||
                                  _error != null ||
                                  episodes.isEmpty)
                                SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: _episodeStatus(),
                                )
                              else if (showFolder) ...[
                                SliverToBoxAdapter(child: _folderHeader()),
                                if (_folderLoading)
                                  const SliverToBoxAdapter(
                                    child: Padding(
                                      padding: EdgeInsets.all(32),
                                      child: Center(
                                        child:
                                            CircularProgressIndicator.adaptive(),
                                      ),
                                    ),
                                  )
                                else ...[
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      4,
                                      20,
                                      8,
                                    ),
                                    sliver: SliverGrid(
                                      key: const ValueKey('folder-grid'),
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: folderColumns,
                                            crossAxisSpacing: 10,
                                            mainAxisSpacing: 10,
                                            mainAxisExtent: DramaTile.extentFor(
                                              context,
                                              folderTileWidth,
                                            ),
                                          ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, index) => _folderTile(index),
                                        childCount: _folderItems.length,
                                      ),
                                    ),
                                  ),
                                  if (_folderHasMore || _folderMoreFailed)
                                    SliverToBoxAdapter(
                                      child: _folderLoadMore(),
                                    ),
                                ],
                                if (!_loading) ...[
                                  SliverToBoxAdapter(
                                    child: _seriesSection(drama),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _recommendedSection(drama),
                                  ),
                                SliverToBoxAdapter(
                                  child: _javdbDetailPanelSection(drama),
                                ),
                                  SliverToBoxAdapter(
                                    child: _javdbMagnetSection(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _webMagnetSection(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _stationMagnetSection(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _pan115Section(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _localMagnetSection(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _descriptionSection(drama),
                                  ),
                                  SliverToBoxAdapter(child: _magnetSection()),
                                  SliverToBoxAdapter(
                                    child: _javdbActorMoviesSection(),
                                  ),
                                  SliverToBoxAdapter(
                                    child: _relatedSection(drama),
                                  ),
                                ],
                              ] else ...[
                                if (_isFolderDrama(drama) && _folderFailed)
                                  SliverToBoxAdapter(
                                    child: _folderErrorBanner(episodes),
                                  ),
                                SliverToBoxAdapter(
                                  child: _seriesSelector(drama),
                                ),
                                SliverToBoxAdapter(child: _lineSelector()),
                                SliverToBoxAdapter(
                                  child: _lineReservationRow(),
                                ),
                                SliverToBoxAdapter(
                                  child: _episodeSummary(
                                    episodes,
                                    currentNumber: watched?.episode,
                                    expanded: showEpisodes,
                                  ),
                                ),
                                // 2026-11-24 用户令：详情页自动写入开关隐藏
                                // （功能默认开，开关只留在设置页）。
                                if (showEpisodes && episodes.length > 1) ...[
                                  SliverToBoxAdapter(
                                    child: EpisodeRangeBar(
                                      key: _episodeAnchor,
                                      episodes: episodes,
                                      page: _episodePage,
                                      title: '分组',
                                      currentNumber: watched?.episode,
                                      onLocate: _locateEpisode,
                                    ),
                                  ),
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      4,
                                      20,
                                      24,
                                    ),
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount:
                                                episodePreviewColumns(
                                                  constraints.maxWidth,
                                                ),
                                            mainAxisExtent: _episodeCardExtent(
                                              context,
                                              constraints.maxWidth,
                                            ),
                                            crossAxisSpacing: 8,
                                            mainAxisSpacing: 10,
                                          ),
                                      delegate: SliverChildBuilderDelegate((
                                        context,
                                        index,
                                      ) {
                                        final episode = visible[index];
                                        // 卡片建出来（进入可见/预取范围）才请求取帧：
                                        // 服务内部去重，只补新增的；内嵌播时不取。
                                        if (_embeddedIndex == null) {
                                          _frameService.prefetch(drama, [
                                            episode,
                                          ]);
                                        }
                                        final preview = previews[start + index];
                                        final frameKey =
                                            EpisodeFrameCache.frameKey(
                                              source: drama.source,
                                              dramaId: drama.id,
                                              episodeNumber: episode.number,
                                            );
                                        final framePath =
                                            _frameKeys.contains(frameKey)
                                            ? EpisodeFrameCache.instance
                                                  .pathForKey(frameKey)
                                            : null;
                                        return EpisodePreviewCard(
                                          key: ValueKey(
                                            'episode-${episode.number}',
                                          ),
                                          episode: episode,
                                          tmdb: preview.tmdb,
                                          stillUrl: preview.stillUrl,
                                          posterUrl: preview.posterUrl,
                                          current:
                                              episode.number ==
                                              watched?.episode,
                                          framePath: framePath,
                                          onPressed: () => _play(start + index),
                                        );
                                      }, childCount: visible.length),
                                    ),
                                  ),
                                ],
                              ],
                              if (!_loading) ...[
                                SliverToBoxAdapter(
                                  child: _seriesSection(drama),
                                ),
                                SliverToBoxAdapter(
                                  child: _recommendedSection(drama),
                                ),
                              SliverToBoxAdapter(
                                child: _javdbDetailPanelSection(drama),
                              ),
                                SliverToBoxAdapter(
                                  child: _javdbMagnetSection(),
                                ),
                                SliverToBoxAdapter(
                                  child: _webMagnetSection(),
                                ),
                                SliverToBoxAdapter(
                                  child: _stationMagnetSection(),
                                ),
                                SliverToBoxAdapter(
                                  child: _pan115Section(),
                                ),
                                SliverToBoxAdapter(
                                  child: _localMagnetSection(),
                                ),
                                SliverToBoxAdapter(
                                  child: _descriptionSection(drama),
                                ),
                                SliverToBoxAdapter(child: _magnetSection()),
                                SliverToBoxAdapter(
                                  child: _javdbActorMoviesSection(),
                                ),
                                SliverToBoxAdapter(
                                  child: _relatedSection(drama),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hero(Drama drama, {required bool ready, required int resumeIndex}) {
    Widget playButton() {
      // 纯装饰：不接手势，整张海报（含圆心）都由 posterTap 接管点播。
      return IgnorePointer(
        child: Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.3),
              border: Border.all(color: Colors.white70, width: 1.5),
            ),
            child: const Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 44,
            ),
          ),
        ),
      );
    }

    Widget posterTap() {
      return Positioned.fill(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('detail-poster-play'),
            onTap: ready ? () => _playFromPoster(resumeIndex) : null,
          ),
        ),
      );
    }

    final detail = _detail;
    final shown = _tmdbPosterDrama(drama);
    final tmdbBackdrop = _tmdb?.backdropUrl(_tmdbConfig) ?? '';
    final backdrop = detail?.backdrop ?? '';
    final urls = <String>[
      if (tmdbBackdrop.isNotEmpty) tmdbBackdrop,
      if (backdrop.isNotEmpty && backdrop != tmdbBackdrop) backdrop,
      // 截帧剧照是本地文件路径：背景链（网络图组件）读不了，
      // 不进背景候选——它们只在剧照区出（2026-11-30）。
      for (final still in detail?.stills ?? const <String>[])
        if (still.isNotEmpty &&
            still != backdrop &&
            still != tmdbBackdrop &&
            !isFrameStillRef(still))
          still,
    ];
    if (urls.isEmpty || !_viewing.posterBackgroundActive) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DramaCover(drama: shown, repository: widget.repository, radius: 0),
            posterTap(),
            playButton(),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AtmosphereBackground(
                url: urls.first,
                repository: widget.repository,
                drama: Drama(
                  id: '${drama.id}#backdrop',
                  source: drama.source,
                  title: drama.title,
                  cover: urls.first,
                ),
              ),
              DramaCover(
                key: ValueKey('backdrop-${urls.first}'),
                drama: Drama(
                  id: '${drama.id}#backdrop',
                  source: drama.source,
                  title: drama.title,
                  cover: urls.first,
                ),
                repository: widget.repository,
                radius: 0,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black12, Colors.black45],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: 104,
                      height: 148,
                      child: DramaCover(
                        drama: shown,
                        repository: widget.repository,
                        radius: 12,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            drama.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (drama.episodes > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '共 ${drama.episodes} 集',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              posterTap(),
              playButton(),
            ],
          ),
        ),
        if (urls.length > 1)
          SizedBox(
            height: 92,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              itemCount: urls.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(right: 10),
                child: SizedBox(
                  width: 128,
                  child: DramaCover(
                    key: ValueKey('still-$index-${urls[index]}'),
                    drama: Drama(
                      id: '${drama.id}#still$index',
                      source: drama.source,
                      title: drama.title,
                      cover: urls[index],
                    ),
                    repository: widget.repository,
                    radius: 10,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 详情页是不是短剧站的（短剧区登记 SourceSite.section == 'drama'）：
  /// 短剧站不插演员区、不做番号匹配；其余站（视频区/未注册/自定义）都插。
  bool _isShortDramaSource(Drama drama) {
    final id = drama.sourceId;
    if (id.isEmpty || !SourceSite.isKnown(id)) return false;
    return SourceSite.byId(id).isDramaSection;
  }

  Widget _descriptionSection(Drama drama) {
    final tmdbOverview = _tmdb?.overview ?? '';
    final rawOverview =
        tmdbOverview.isNotEmpty ? tmdbOverview : drama.description;
    // 站点简介常带 HTML（女优库 vod_content 如 <p>...</p>），直接显示会露出标签；
    // 先拆段去标签再显示，纯文本简介不受影响。
    final overview = htmlToParagraphs(rawOverview).join('\n');
    final fromTmdb = tmdbOverview.isNotEmpty;
    if (overview.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('简介', style: Theme.of(context).textTheme.titleMedium),
              if (fromTmdb) ...[
                const SizedBox(width: 8),
                Text(
                  '资料来源：TMDB',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            overview,
            maxLines: _expandedDescription ? null : 3,
            overflow: _expandedDescription
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: TextStyle(color: colors.onSurfaceVariant, height: 1.6),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () =>
                  setState(() => _expandedDescription = !_expandedDescription),
              child: Text(_expandedDescription ? '收起简介' : '展开简介'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _magnetSection() {
    // py 源详情的磁力由 _stationMagnetSection 接管（可播+
    // 离线），本展示区让位避免同批磁力出两遍；其他来源照旧。
    if (_stationMagnets.isNotEmpty) return const SizedBox.shrink();
    final magnets = _detail?.magnets ?? const <MagnetLink>[];
    if (magnets.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('磁力链接', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '磁力播放已移除：仅展示链接信息，暂不支持播放',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final magnet in magnets)
            ListTile(
              key: ValueKey('detail-magnet-${magnet.url}'),
              contentPadding: EdgeInsets.zero,
              title: Text(magnet.name.isEmpty ? '磁力链接' : magnet.name),
              subtitle: magnet.metaLabel.isEmpty
                  ? null
                  : Text(magnet.metaLabel),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('磁力链接暂不支持播放'))),
            ),
        ],
      ),
    );
  }

  /// JavDB 磁力区（放在在线线路区下面）：名称 + 大小/日期
  /// 副标照 _magnetSection 的样子。2026-11-30 起点按=走磁
  /// 力播放链（_playMagnetUrls：P2P 直连/115 离线，与本地
  /// 库磁力同一条 MagnetLineLauncher）——在线独有作品也要
  /// 有可播磁力路（用户令：本地＋在线＋磁力/网盘多路并
  /// 存）；复制降为行尾按钮。数据为空整区不显示
  /// （_loadJavdbExtras 填 _javdbMagnets）。不并入通用
  /// _magnetSection：它的点按口径是「暂不支持播放」提示，
  /// 改它会动通用详情页既有行为。
  Widget _javdbMagnetSection() {
    if (_javdbMagnets.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('javdb-magnets-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('磁力链接', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '来源：JavDB · 点按播放，右侧按钮复制',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final magnet in _javdbMagnets)
            ListTile(
              key: ValueKey('javdb-magnet-${magnet.url}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline_rounded),
              title: Text(magnet.name.isEmpty ? '磁力链接' : magnet.name),
              subtitle: magnet.metaLabel.isEmpty
                  ? null
                  : Text(magnet.metaLabel),
              trailing: IconButton(
                key: ValueKey('javdb-magnet-copy-${magnet.url}'),
                icon: const Icon(Icons.copy_outlined, size: 18),
                tooltip: '复制磁力链接',
                onPressed: () => unawaited(_copyMagnet(magnet.url)),
              ),
              onTap: _magnetLineBusy
                  ? null
                  : () => unawaited(_playMagnetUrls([magnet.url])),
            ),
        ],
      ),
    );
  }

  /// 在线磁力补位区（2026-11-30）：本地库没磁力时按番号去
  /// 磁力站查回的磁力（_loadWebMagnets 填 _webMagnets）。
  /// 样子与点按口径照 _javdbMagnetSection：逐条列出、点按
  /// 走磁力播放链、行尾按钮复制；每条副标带来源站名（出
  /// 处逐条可辨）。数据为空整区不显示。
  Widget _webMagnetSection() {
    if (_webMagnets.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('web-magnets-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('磁力链接', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '在线补位 · 点按播放，右侧按钮复制',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final hit in _webMagnets)
            ListTile(
              key: ValueKey('web-magnet-${hit.link.url}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline_rounded),
              title: Text(hit.link.name.isEmpty ? '磁力链接' : hit.link.name),
              subtitle: Text(
                [
                  hit.sourceLabel,
                  if (hit.link.metaLabel.isNotEmpty) hit.link.metaLabel,
                ].join(' · '),
              ),
              trailing: IconButton(
                key: ValueKey('web-magnet-copy-${hit.link.url}'),
                icon: const Icon(Icons.copy_outlined, size: 18),
                tooltip: '复制磁力链接',
                onPressed: () => unawaited(_copyMagnet(hit.link.url)),
              ),
              onTap: _magnetLineBusy
                  ? null
                  : () => unawaited(_playMagnetUrls([hit.link.url])),
            ),
        ],
      ),
    );
  }

  /// 站方详情磁力区（2026-12-01 1wk 全量补齐）：py 站详情
  /// 自带的磁力表（_stationMagnets，数据来自 _detail.magnets
  /// 的 py 路映射）。样子与点按口径照 _javdbMagnetSection：
  /// 逐条列出、点按走磁力播放链、行尾按钮复制，副标带出
  /// 处。数据为空整区不显示；非 py 源详情不接管（通用
  /// _magnetSection 照旧展示）。
  Widget _stationMagnetSection() {
    final magnets = _stationMagnets;
    if (magnets.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('station-magnets-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('磁力链接', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '来源：站方详情 · 点按播放，右侧按钮复制',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final magnet in magnets)
            ListTile(
              key: ValueKey('station-magnet-${magnet.url}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline_rounded),
              title: Text(magnet.name.isEmpty ? '磁力链接' : magnet.name),
              subtitle: magnet.metaLabel.isEmpty
                  ? null
                  : Text(magnet.metaLabel),
              trailing: IconButton(
                key: ValueKey('station-magnet-copy-${magnet.url}'),
                icon: const Icon(Icons.copy_outlined, size: 18),
                tooltip: '复制磁力链接',
                onPressed: () => unawaited(_copyMagnet(magnet.url)),
              ),
              onTap: _magnetLineBusy
                  ? null
                  : () => unawaited(_playMagnetUrls([magnet.url])),
            ),
        ],
      ),
    );
  }

  /// 115 区（在线线路区附近，磁力区下面）：未登录只出一行
  /// 提示；网盘已存该番号文件出「115 播放」行，点按在本页
  /// 直达正式播放器（_playPan115Line，不跳网盘页）；已自动
  /// 离线未下完显示「已提交 115 离线」与进度，下完自动转
  /// 播放行。没存也没磁力时整区不显示（_startPan115 维护）。
  Widget _pan115Section() {
    final colors = Theme.of(context).colorScheme;
    if (_pan115LoginHint) {
      return Padding(
        key: const ValueKey('actress-pan115-section'),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Row(
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                // 轻提示口径（2026-11-26 用户令）：115 不是播放
                // 前置条件，未登录只留这一行、不弹窗不挡播放；
                // 登录入口指向 App 现行网盘页登录，演员库不另
                // 建登录界面。
                '115 未登录，登录后可自动离线并在本页播放（去网盘页登录）；未登录不影响在线与本地线路播放',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5),
              ),
            ),
          ],
        ),
      );
    }
    final file = _pan115File;
    if (file == null && !_pan115Submitted) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const ValueKey('actress-pan115-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('115', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (file != null)
            ListTile(
              key: const ValueKey('actress-pan115-play'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline_rounded),
              title: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: const Text('115 网盘 · 点按播放'),
              onTap: () => unawaited(_playPan115Line()),
            )
          else ...[
            InkWell(
              onTap: _showPan115WaitHint,
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_download_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _pan115Percent == null
                        ? '已提交 115 离线，正在下载…'
                        : '已提交 115 离线，下载中 ${(_pan115Percent! * 100).round()}%',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _pan115Percent),
          ],
        ],
      ),
    );
  }

  /// 本地库磁力线路区（2026-11-29 磁力三腿接通）：可播磁
  /// 力非空才出（本地库磁力优先、没有时 JavDB 补的磁力，
  /// 见 _playableMagnetUrls）；115 已存文件/已提交离线时
  /// 让位给 115 区（同一件事不摆两行）。点播走
  /// _playMagnetUrls。
  Widget _localMagnetSection() {
    if (_playableMagnetUrls.isEmpty ||
        _pan115File != null ||
        _pan115Submitted) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const ValueKey('actress-local-magnet-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('磁力', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ListTile(
            key: const ValueKey('actress-local-magnet-play'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle_outline_rounded),
            title: Text(
              _magnetLineBusy && _magnetLineStatus.isNotEmpty
                  ? _magnetLineStatus
                  : '磁力 · 点按播放',
            ),
            subtitle: Text(
              _p2pLineAvailable
                  ? 'P2P 直连边下边播，播不了自动转 115 离线'
                  : '点按自动走 115 离线：网盘有片直接播，没有自动下载',
            ),
            trailing: _magnetLineBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: _magnetLineBusy
                ? null
                : () => unawaited(_playMagnetUrls(_playableMagnetUrls)),
          ),
        ],
      ),
    );
  }

  /// 可播磁力（播放键与磁力行的取数口）：本地库磁力优先，
  /// 本地没有时用 JavDB 按番号补的磁力，再没有用磁力站在
  /// 线补位的——多路并存、本地第一优先（2026-11-28 用户令
  /// 「数据库有就播放数据库」；2026-11-30 用户令磁力/网盘
  /// 线路与本地、在线多路并存）。
  List<String> get _playableMagnetUrls => _localMagnets.isNotEmpty
      ? _localMagnets
      : _javdbMagnets.isNotEmpty
      ? [for (final magnet in _javdbMagnets) magnet.url]
      : _webMagnets.isNotEmpty
      ? [for (final hit in _webMagnets) hit.link.url]
      : [for (final magnet in _stationMagnets) magnet.url];

  /// 磁力线路点播：P2P 直连第一路（引擎装好且启用时），
  /// 协调器内部播不了自动切 115 离线链；引擎不可用直接走
  /// 115 离线链。结论处理与片库详情页 _handleMagnetOutcome
  /// 同口径（见 _handleMagnetDriveOutcome）。
  Future<void> _playMagnetUrls(List<String> magnetUrls) async {
    if (_magnetLineBusy || magnetUrls.isEmpty) return;
    final avId = _magnetWorkAvId(widget.drama) ?? '';
    final launcher = MagnetLineLauncher(
      engineReady: magnetEngineReady,
      clientProvider: productionMagnetClient,
      gateway: widget.pan115Gateway,
    );
    _magnetLauncher = launcher;
    setState(() {
      _magnetLineBusy = true;
      _magnetLineStatus = '正在准备磁力播放…';
    });
    try {
      final outcome = await launcher.play(
        code: avId,
        magnetUrls: magnetUrls,
        onStatus: (status) {
          if (mounted) setState(() => _magnetLineStatus = status);
        },
      );
      if (!mounted) return;
      switch (outcome.kind) {
        case MagnetLineOutcomeKind.p2p:
          final drama = widget.drama;
          // P2P 回环地址是会话级的，不走 _pushDirectDetail
          // 的线路缓存记账（免得把失效的本机地址记成线路）。
          await pushPlayer<void>(
            context,
            detail: DramaDetail(
              Drama(
                id: 'p2p:magnet:${avId.isEmpty ? drama.id : avId}',
                source: 'p2p',
                sourceId: '',
                title: drama.title,
                cover: drama.cover,
                tags: drama.tags,
              ),
              [
                Episode({
                  'id': outcome.p2pUrl,
                  'title': '正片',
                  'direct': true,
                  'headers': const <String, String>{},
                }, 1),
              ],
            ),
            initialIndex: 0,
            // P2P 的 detail.id 是拼的（p2p:magnet:<番号>）：断点按
            // 宿主作品存读，与 115 直达同一口径。
            resumeScopeId: resumeScopeId(drama.source, drama.id),
            repository: widget.repository,
            store: widget.store,
            queue: widget.queue,
          );
        case MagnetLineOutcomeKind.drive:
          await _handleMagnetDriveOutcome(outcome.driveOutcome!);
        case MagnetLineOutcomeKind.failed:
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(outcome.message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _magnetLineBusy = false;
          _magnetLineStatus = '';
        });
      }
    }
  }

  /// 115 离线链结论处理（与片库详情页同口径）：有片直达
  /// 播放器；未登录出本页登录提示行＋中文引导；已提交/下载
  /// 中转入 115 区进度跟随；失败中文提示。
  Future<void> _handleMagnetDriveOutcome(MagnetPlayOutcome outcome) async {
    switch (outcome.kind) {
      case MagnetPlayOutcomeKind.playable:
        final drama = widget.drama;
        await _pushDirectDetail(
          DramaDetail(
            Drama(
              id: 'pan115:magnet:${drama.id}',
              source: 'pan115',
              sourceId: '',
              title: drama.title,
              cover: drama.cover,
              tags: drama.tags,
            ),
            [
              Episode({
                'id': outcome.url,
                'title': '正片',
                'direct': true,
                'headers': outcome.headers,
              }, 1),
            ],
          ),
        );
      case MagnetPlayOutcomeKind.needsLogin:
        setState(() => _pan115LoginHint = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('115 还没登入：先去底部「网盘」页登入 115，再回来点播'),
            duration: Duration(seconds: 5),
          ),
        );
      case MagnetPlayOutcomeKind.submitted:
      case MagnetPlayOutcomeKind.downloading:
        setState(() {
          _pan115Submitted = true;
          _pan115Percent = null;
        });
        final avId = _magnetWorkAvId(widget.drama);
        if (avId != null && avId.isNotEmpty) {
          _startPan115Polling(avId, _generation);
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(outcome.message)));
      case MagnetPlayOutcomeKind.failed:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(outcome.message)));
    }
  }

  Future<void> _copyMagnet(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('磁力链接已复制')));
  }

  Widget _tmdbEpisodeSection() {
    final tmdb = _tmdb;
    if (tmdb == null || !tmdb.isTv || tmdb.episodes.isEmpty) {
      return const SizedBox.shrink();
    }
    final shown = tmdb.episodes.take(10).toList();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('剧集预览', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(width: 8),
              Text(
                '资料来源：TMDB',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final episode in shown)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: CircleAvatar(child: Text('${episode.episodeNumber}')),
              title: Text(
                episode.name.isEmpty
                    ? '第 ${episode.episodeNumber} 集'
                    : episode.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: episode.airDate.isNotEmpty
                  ? Text(episode.airDate)
                  : null,
            ),
          if (tmdb.episodes.length > shown.length)
            Text(
              '共 ${tmdb.episodes.length} 集',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
        ],
      ),
    );
  }

  /// 相关剧集区：同系列其它季按季号升序排卡，当前这季标“当前”且
  /// 点按无动作；点其它季的卡进那一季详情页（与选季 chips 同一
  /// 跳转，含新季提醒已读标记）。数据口径：站方相关接口优先（季号
  /// 可信），接口没有/不可用时回落标题规律在站内候选里分组；合并
  /// 与去重见 hongguoMergedSeasonEntries。无兄弟季时隐藏。
  /// 落点：窄屏布局推荐视频区之前；宽屏/TV 左栏相关推荐之前。
  Widget _seriesSection(Drama drama) {
    final entries = hongguoMergedSeasonEntries(
      anchor: drama,
      apiSeasons: [
        for (final work in _apiRelated)
          if (!work.upcoming && work.seriesId.isNotEmpty)
            (drama: work.toDrama(), seasonIndex: work.seasonIndex),
      ],
      candidates: {
        ...?_detail?.related,
        ...widget.store.seriesDramasFor(drama),
      },
    );
    if (entries.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('相关剧集', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = (constraints.maxWidth / 150).floor().clamp(2, 6);
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * 10) / columns;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: DramaTile.extentFor(context, tileWidth),
                ),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final isCurrent = entry.drama.id == drama.id;
                  return DramaTile(
                    key: ValueKey('series-card-${entry.drama.id}'),
                    drama: entry.drama,
                    repository: widget.repository,
                    subtitle: entry.label,
                    topBadge: isCurrent ? '当前' : null,
                    onTap: isCurrent
                        ? () {}
                        : () => _openSeriesDrama(entry.drama),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  /// 推荐视频区：选集区下方，取本站视频（同分类优先），卡片与相关
  /// 推荐同一套样式，点卡进详情页（不直接播）；无数据时隐藏。
  /// 落点：窄屏布局选集网格之后、跨站选线区之前（帧画面缩小后空出
  /// 的位置）；宽屏/TV 双栏布局不放（右侧是选集浏览器，左栏已有
  /// 相关推荐）。
  Widget _recommendedSection(Drama drama) {
    if (_recommended.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('推荐视频', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              // 2026-11-24 用户令：推荐视频卡片小一半——列宽档 150→85，
              // 390 宽手机 4 列（单卡约 90 宽，原 2 列约 175 宽）。
              final columns = (constraints.maxWidth / 85).floor().clamp(2, 6);
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * 10) / columns;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: DramaTile.extentFor(context, tileWidth),
                ),
                itemCount: _recommended.length,
                itemBuilder: (context, index) => DramaTile(
                  key: ValueKey('recommended-${_recommended[index].id}'),
                  drama: _recommended[index],
                  repository: widget.repository,
                  onTap: () => _openRelated(_recommended, _recommended[index]),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// 文件夹作品区标题：已加载部数只作进度提示，不是总数。
  Widget _folderHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Row(
        children: [
          Expanded(
            child: Text('作品', style: Theme.of(context).textTheme.titleMedium),
          ),
          if (_folderItems.isNotEmpty)
            Text(
              '已加载 ${_folderItems.length} 部',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  /// 文件夹作品卡：与站内其他视频列表同一套 DramaTile，有封面
  /// 显示封面、无封面显示占位卡；点卡进该作品详情页（正常详情
  /// 流程、不直播）。
  DramaTile _folderTile(int index) {
    final item = _folderItems[index];
    return DramaTile(
      key: ValueKey('folder-${item.id}'),
      drama: item,
      repository: widget.repository,
      onTap: () => _openRelated(_folderItems, item),
    );
  }

  /// 文件夹目录分页按钮：有更多页时“加载更多”，翻页失败时变重试。
  Widget _folderLoadMore() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Center(
        child: _folderLoadingMore
            ? const CircularProgressIndicator.adaptive()
            : TextButton(
                key: const ValueKey('folder-load-more'),
                onPressed: () => unawaited(_loadFolder()),
                child: Text(_folderMoreFailed ? '加载失败，点按重试' : '加载更多'),
              ),
      ),
    );
  }

  /// 文件夹目录失败横条：目录失败/回空时退回选集 UI，本横条留在
  /// 选集区上方提示重试，不留空白页。只有一集时选集区本身不画
  /// （2026-11-24 用户令），文案不说“已显示选集”。
  Widget _folderErrorBanner(List<Episode> episodes) {
    final shown = episodes.length > 1 ? '，已显示选集' : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(child: Text('作品列表加载失败$shown')),
              TextButton(
                key: const ValueKey('folder-retry'),
                onPressed: () => unawaited(_loadFolder(reset: true)),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 文件夹作品网格（宽屏右栏用）：与窄屏网格同一套卡片与列数算法。
  Widget _folderGridView() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 150).floor().clamp(2, 6);
        final tileWidth = (constraints.maxWidth - (columns - 1) * 10) / columns;
        return GridView.builder(
          key: const ValueKey('folder-grid'),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: DramaTile.extentFor(context, tileWidth),
          ),
          itemCount: _folderItems.length,
          itemBuilder: (context, index) => _folderTile(index),
        );
      },
    );
  }

  /// 「她们还演出过」（AvPlay 版式，2026-11-27）：本片演员
  /// 的其他作品横排卡（海报 + 番号 + 标题），数据是 JavDB
  /// v4 详情的 actor_movies；空时整区不出、不占位。点卡进
  /// 该作品详情页（走 _openRelated 同一条导航）。
  Widget _javdbActorMoviesSection() {
    final movies = _javdbActorMovies;
    if (movies.isEmpty) return const SizedBox.shrink();
    final dramas = [for (final movie in movies) _javdbMovieDrama(movie)];
    return Padding(
      key: const ValueKey('detail-javdb-actor-movies'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('她们还演出过', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          SizedBox(
            height: 196,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: movies.length,
              itemBuilder: (context, index) {
                final movie = movies[index];
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: SizedBox(
                    width: 104,
                    child: InkWell(
                      onTap: () => _openRelated(dramas, dramas[index]),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 2 / 3,
                            child: DramaCover(
                              drama: dramas[index],
                              repository: widget.repository,
                              radius: 10,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            movie.number,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            movie.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _relatedSection(Drama drama) {
    final related = _detail?.related ?? const <Drama>[];
    if (related.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _relatedFromJavdb ? '你可能也喜欢' : '相关推荐',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              // 2026-11-24 用户令：相关推荐卡片小一半——与推荐视频同一档
              // （列宽档 150→85，390 宽手机 4 列，单卡约 90 宽）。
              final columns = (constraints.maxWidth / 85).floor().clamp(2, 6);
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * 10) / columns;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: DramaTile.extentFor(context, tileWidth),
                ),
                itemCount: related.length,
                itemBuilder: (context, index) => DramaTile(
                  key: ValueKey('related-${related[index].id}'),
                  drama: related[index],
                  repository: widget.repository,
                  onTap: () => _openRelated(related, related[index]),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openRelated(List<Drama> related, Drama target) async {
    if (_profileEpoch != widget.store.profileEpoch ||
        target.id == (_detail?.drama.id ?? widget.drama.id)) {
      return;
    }
    // 2026-11-23 播着片点推荐视频：先停当前这部（否则旧片音频继续、
    // 画面不切），新详情页进页即播下一部；没在播时照旧只进详情页。
    final wasPlaying = _embeddedIndex != null;
    if (wasPlaying) _closeEmbedded();
    await Navigator.of(context).push(
      appPageRoute<void>(
        settings: const RouteSettings(name: 'detail'),
        builder: (_) => DetailScreen(
          drama: target,
          repository: widget.repository,
          store: widget.store,
          pan115Gateway: widget.pan115Gateway,
          onTagTap: widget.onTagTap,
          queue: PlaybackQueue.around(related, target),
          autoPlayOnOpen: wasPlaying,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _episodeStatus() {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator.adaptive(),
        ),
      );
    }
    // 后台搜线状态（2026-11-29 名单隐藏口径）：只剩一句
    // 人话——找线中一句、全灭一句（全失败与真没找到分开
    // 一句），不再有逐家名单与各自状态。
    if (_error == null &&
        _detail != null &&
        _detail!.episodes.isEmpty &&
        _codeLinePhase == _CodeLinePhase.searching) {
      return const Center(
        key: ValueKey('code-line-searching'),
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator.adaptive(),
              SizedBox(height: 16),
              Text('正在找最快的线路…'),
            ],
          ),
        ),
      );
    }
    // 本地库磁力在手时不许出「暂无可播线路/暂时没有可播
    // 集数」死胡同（2026-11-29 用户实报）：指到下方磁力
    // 线路行，海报点按也能直接播。
    if (_error == null &&
        _detail != null &&
        _detail!.episodes.isEmpty &&
        _localMagnets.isNotEmpty) {
      return const Center(
        key: ValueKey('magnet-line-hint'),
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('这部作品走磁力线路，点下方「磁力」行就能播'),
        ),
      );
    }
    if (_error == null &&
        _detail != null &&
        _detail!.episodes.isEmpty &&
        (_codeLinePhase == _CodeLinePhase.none ||
            _codeLinePhase == _CodeLinePhase.failed)) {
      return StatusPanel(
        key: const ValueKey('code-line-none'),
        title: '暂无可播线路',
        message: _codeLinePhase == _CodeLinePhase.failed
            ? '在线查找失败，请检查网络后重试。'
            : '各个在线来源都没有找到这部片的播放地址。',
        onRetry: _load,
        secondaryAction: _sourceDiagnostics,
      );
    }
    return StatusPanel(
      title: _error != null ? '剧集信息暂时不可用' : '暂时没有可播放的集数',
      message: _error ?? '可以更新剧集信息后重试。',
      onRetry: _load,
      secondaryAction: _sourceDiagnostics,
    );
  }

  Widget _episodeSummary(
    List<Episode> episodes, {
    required int? currentNumber,
    required bool expanded,
  }) {
    // 2026-11-24 用户令：只有一集时不画选集区（选集超过 1 集才出现）；
    // 单集点海报播。
    if (episodes.length <= 1) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final current = currentNumber == null ? '' : ' · 当前第 $currentNumber 集';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Material(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _episodesExpanded = !expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.grid_view_rounded, color: colors.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '选集 · ${episodes.length} 集$current',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(expanded ? '收起' : '展开'),
                const SizedBox(width: 2),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lineSelector() {
    final detail = _detail;
    if (detail == null || !_hasAudioLine(detail)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('阅读'),
            selected: !_audioLine,
            onSelected: (_) {
              if (_audioLine) {
                setState(() {
                  _audioLine = false;
                  _embeddedIndex = null;
                });
              }
            },
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('听书'),
            selected: _audioLine,
            onSelected: (_) {
              if (!_audioLine) {
                setState(() {
                  _audioLine = true;
                  _embeddedIndex = null;
                });
              }
            },
          ),
        ],
      ),
    );
  }

  /// 当前详情里的线路块（按每集的线路来源分组、块首集下
  /// 标升序）：预约设置只认这些已经在详情里成块、可直接
  /// 点播的线路——站内线路／本地库线路／已接入的追加线
  /// 路；备选列与线路缓存不进设置名单（名单隐藏口径不
  /// 破，见本批报告落点裁决）。
  List<({String sourceId, String label, int firstIndex})> _detailLineBlocks(
    DramaDetail detail,
  ) {
    final blocks = <({String sourceId, String label, int firstIndex})>[];
    final seen = <String>{};
    for (var i = 0; i < detail.episodes.length; i++) {
      final sourceId = _episodeLineSource(detail, i);
      if (!seen.add(sourceId)) continue;
      blocks.add((
        sourceId: sourceId,
        label: _lineSourceLabel(sourceId),
        firstIndex: i,
      ));
    }
    return blocks;
  }

  /// 备选线路行（2026-11-30 用户令：预约切线）：给这部作
  /// 品指定一条备选线路，播中主线路判死时第一顺位切它
  /// （见 _switchToNextCodeLine）。只在非点卡链流程（与
  /// _attachCodeLines 同一守卫）、能提出番号、且详情内线
  /// 路块 ≥2 或已有预约时出现；其余页面逐字不变。
  Widget _lineReservationRow() {
    if (widget.nextLineOnExhausted != null || widget.onRetryProbe != null) {
      return const SizedBox.shrink();
    }
    final detail = _detail;
    if (detail == null || detail.episodes.isEmpty) {
      return const SizedBox.shrink();
    }
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return const SizedBox.shrink();
    final blocks = _detailLineBlocks(detail);
    final reserved = _reservedLine;
    if (blocks.length < 2 && reserved == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          Text(
            '备选线路',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              reserved == null ? '未设置' : reserved.sourceLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: () => unawaited(_showLineReservationPicker(blocks)),
            child: Text(reserved == null ? '设置' : '更换'),
          ),
          if (reserved != null)
            TextButton(
              onPressed: () => unawaited(_clearLineReservation()),
              child: const Text('清除'),
            ),
        ],
      ),
    );
  }

  /// 预约设置弹层：只列当前详情里成块的线路（见
  /// _detailLineBlocks），点一条即存为这部作品的预约；
  /// 已有预约时多一条「取消备选」。
  Future<void> _showLineReservationPicker(
    List<({String sourceId, String label, int firstIndex})> blocks,
  ) async {
    final reserved = _reservedLine;
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  '设为备选线路',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '正在播的线路坏掉时，先切你指定的这条；不设就按测速顺序自动换。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              for (final block in blocks)
                ListTile(
                  title: Text(block.label),
                  trailing: reserved?.sourceId == block.sourceId
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(block.sourceId),
                ),
              if (reserved != null)
                ListTile(
                  title: const Text('取消备选'),
                  onTap: () => Navigator.of(sheetContext).pop(''),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return;
    if (picked.isEmpty) {
      await _lineReservation.clear(avId);
      if (mounted) setState(() => _reservedLine = null);
      return;
    }
    final block = blocks.where((row) => row.sourceId == picked).firstOrNull;
    if (block == null) return;
    await _lineReservation.reserve(
      avId,
      sourceId: block.sourceId,
      sourceLabel: block.label,
    );
    // 回读为准：写不进就当没设上，界面不假装成功。
    final saved = await _lineReservation.reservationFor(avId);
    if (mounted) setState(() => _reservedLine = saved);
  }

  Future<void> _clearLineReservation() async {
    final avId = _currentAvId();
    if (avId == null || avId.isEmpty) return;
    await _lineReservation.clear(avId);
    if (mounted) setState(() => _reservedLine = null);
  }

  void _locateEpisode(int index) {
    setState(() {
      _episodePage = index ~/ episodePageSize;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _episodeAnchor.currentContext;
      if (!mounted || anchor == null || !_detailScroll.hasClients) return;
      final render = anchor.findRenderObject();
      if (render is! RenderBox || !render.hasSize) return;
      final viewport = RenderAbstractViewport.maybeOf(render);
      if (viewport == null) return;
      final start = viewport.getOffsetToReveal(render, 0).offset;
      final extent = _episodeCardExtent(context, render.size.width);
      final columns = episodePreviewColumns(render.size.width);
      final target =
          start +
          render.size.height +
          (index % episodePageSize ~/ columns) * (extent + 10) -
          _detailScroll.position.viewportDimension * .3;
      _detailScroll.animateTo(
        target.clamp(0.0, _detailScroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  /// 预览图卡片的网格高度：16:9 图 + 文字区（标题一行 + 副标题一行，
  /// 随文字缩放放大，上限 1.4 倍）。网格与定位滚动共用同一算法。
  double _episodeCardExtent(BuildContext context, double width) {
    final columns = episodePreviewColumns(width);
    final tileWidth = (width - 40 - (columns - 1) * 8) / columns;
    return episodePreviewCardExtent(context, tileWidth);
  }

  List<DetailTag> _effectiveTags(Drama drama) {
    final structured = _detail?.tags ?? const <DetailTag>[];
    if (structured.isNotEmpty) return structured;
    return [for (final name in drama.tags) DetailTag(id: name, name: name)];
  }

  void _onTagPressed(Drama drama, DetailTag tag) {
    final onTagTap = widget.onTagTap;
    if (onTagTap != null) {
      onTagTap(drama.source, tag.id, tag.name);
      return;
    }
    // TODO(shell): 标签目录入口未注入时仅提示，接入后走 onTagTap 回调。
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('标签浏览入口待接入')));
  }

  /// 头区演员行是否显示：非短剧、非文件夹，且匹配到了演员或导演。
  /// 番号元数据没命中时，桥层结构化演员名（castNames）非空也画
  /// （2026-11-28 片库详情对齐批：非 JAV 内容此前永远匹配不到
  /// 番号链，演员区恒空）。
  bool _showCastRow(Drama drama) {
    if (drama.isFolder || _isShortDramaSource(drama)) {
      return false;
    }
    final meta = _codeMeta;
    if (meta != null) {
      return meta.cast.isNotEmpty || meta.director.isNotEmpty;
    }
    return _detail?.castNames.isNotEmpty ?? false;
  }

  /// 演员区（2026-11-26 照 AvPlay 详情页截图改卡片排）：标题
  /// 「演员」+ 横排照片卡（照片 + 底部白条名字），男女演员都
  /// 列（数据来自番号元数据 castWithAvatars，含男优）；导演
  /// 放标题行右侧小字。点卡走与原文字标签同一入口
  /// （_onTagPressed）。原形态是 ActionChip 小头像行
  /// （2026-11-24），本版按截图换卡片，键与点按行为不变。
  Widget _castChipsRow(Drama drama) {
    final meta = _codeMeta;
    // 番号元数据没命中时回落桥层结构化演员名：只有名字没有
    // 头像（卡片回落名字首字占位），导演行不画（桥层导演在
    // 信息卡里）。两路都没有时 _showCastRow 已挡住、不会进
    // 到这里。
    final cast =
        meta?.castWithAvatars ??
        [
          for (final name in _detail?.castNames ?? const <String>[])
            (name: name, avatarUrl: ''),
        ];
    final director = meta?.director ?? '';
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '演员',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (director.isNotEmpty)
                Text(
                  '导演：$director',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final actor in cast) ...[
                  _castCard(drama, actor),
                  const SizedBox(width: 10),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 演员照片卡（规格表 UI_SPEC.md 已证实项：白卡、卡内
  /// 4dp 内边距、照片 1:1 正方形、名字 13sp SemiBold）：
  /// 照片下方白条名字，点卡走标签搜索入口。
  Widget _castCard(Drama drama, ({String name, String avatarUrl}) actor) {
    Widget placeholder() => ColoredBox(
      color: const Color(0xFFF1F1F3),
      child: Center(
        child: Text(
          actor.name.isEmpty ? '?' : actor.name.characters.first,
          style: const TextStyle(
            color: Color(0xFF8E8E93),
            fontSize: 26,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
    return InkWell(
      key: ValueKey('cast-${actor.name}'),
      onTap: () => _onTagPressed(
        drama,
        DetailTag(id: actor.name, name: actor.name),
      ),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 92,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: Colors.white,
        ),
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 84,
                height: 84,
                // 头像走共用多地址入口（2026-11-29）：库里/
                // JavDB 地址打不开时按名换同人头像，jdbstatic
                // 加密图也解得出；全失败回落首字占位。
                child: ActressAvatarImage(
                  name: actor.name,
                  candidates: [actor.avatarUrl],
                  placeholder: placeholder(),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              actor.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF191919),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 信息卡（2026-11-26 照 AvPlay 详情页截图）：圆角深色卡里
  /// 逐行列 番号 / 发行日期 / 长度 / 制作商——只放真有的字段：
  /// 番号来自番号元数据或番号形标签；日期优先详情自带的
  /// extraInfo、其次 Drama.onlineDate；其余行全走 extraInfo
  /// （在线源详情页自带字段、本地库厂牌）。系列与评分：详情
  /// 自带 extraInfo 有真值照显；没有时由 JavDB 补充链按番号
  /// 补（_loadJavdbExtras，评分照接口原值、人数照原值），
  /// 两路都拿不到就不显示、不编（用户令），截图里的金色
  /// 缎带评分徽标同理不挂。番号可点复制。没有番号也没有附
  /// 加信息时整卡不显示（普通剧集不受影响）。
  Widget _infoCard(Drama drama) {
    final extra = _detail?.extraInfo ?? const <(String, String)>[];
    String extraValue(String label) {
      for (final row in extra) {
        if (row.$1 == label) return row.$2;
      }
      return '';
    }

    var code = _codeMeta?.code ?? '';
    if (code.isEmpty) {
      for (final tag in drama.tags) {
        final value = tag.trim();
        if (RegExp(r'^[A-Za-z]{2,}-?[0-9]{2,}').hasMatch(value)) {
          code = value;
          break;
        }
      }
    }
    final rows = <(String, String, bool)>[
      if (code.isNotEmpty) ('番号', code, true),
      if (extraValue('发行日期').isNotEmpty)
        ('发行日期', extraValue('发行日期'), false)
      else if (drama.onlineDate.isNotEmpty)
        ('发行日期', drama.onlineDate, false),
      for (final row in extra)
        if (row.$1 != '发行日期' && row.$2.isNotEmpty)
          (row.$1, row.$2, false),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    // 评分缎带（AvPlay 版式，2026-11-27）：评分行带真分数时，
    // 数字另以橙色缎带挂信息卡右上角；没分数整带不出。
    var scoreRibbon = '';
    for (final row in extra) {
      if (row.$1 != '评分') continue;
      final match = RegExp(r'^\s*(\d+(?:\.\d+)?)').firstMatch(row.$2);
      if (match != null) scoreRibbon = match.group(1)!;
    }
    return Padding(
      key: const ValueKey('detail-info-card'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 72,
                      child: Text(
                        '${row.$1}：',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    Expanded(
                      child: row.$3
                          ? InkWell(
                              key: const ValueKey('detail-info-code'),
                              onTap: () => unawaited(_copyCode(row.$2)),
                              child: Text(
                                row.$2,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            )
                          : Text(
                              row.$2,
                              style: const TextStyle(fontSize: 13.5),
                            ),
                    ),
                  ],
                ),
              ),
            ],
            ),
          ),
          if (scoreRibbon.isNotEmpty)
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                key: const ValueKey('detail-score-ribbon'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFF59E0B),
                  borderRadius: BorderRadius.only(
                    topRight: Radius.circular(14),
                    bottomLeft: Radius.circular(12),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star, size: 13, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      scoreRibbon,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('番号已复制')));
  }

  /// 剧照区（2026-11-26 照 AvPlay 详情页截图）：标题「剧照」+
  /// 右侧「全部 N >」+ 横排横构图剧照可滑。数据认详情自带
  /// 的 stills（在线源取页内剧照区、py 源取页内剧照）与
  /// JavDB 按番号补的预览图（自带为空才补，见
  /// _loadJavdbStills）；两路都拿不到时 stills 为空、整区
  /// 不显示，不拿封面冒充、不编数量（用户令）。头区那条
  /// stills 缩略条是换背景图用的，与本区并存、职能不同。
  Widget _stillsSection(Drama drama) {
    final seen = <String>{};
    final stills = <String>[
      for (final s in _detail?.stills ?? const <String>[])
        if (s.isNotEmpty && s != drama.cover && seen.add(s)) s,
    ];
    if (stills.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('detail-stills-section'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('剧照', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              if (stills.length > 3)
                InkWell(
                  key: const ValueKey('detail-stills-all'),
                  onTap: () => Navigator.of(context).push(
                    appPageRoute<void>(
                      settings: const RouteSettings(name: 'stills'),
                      builder: (_) => _StillsAllPage(stills: stills),
                    ),
                  ),
                  child: Text(
                    '全部 ${stills.length} >',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 104,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: stills.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(right: 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: AspectRatio(
                    aspectRatio: 16 / 10,
                    child: _detailStillImage(stills[index]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 标签行：演员行已显示时，把演员标签藏掉（不与头像行重复显示
  /// 同一个人）。标签名常把多人用“、”拼成一个（如“佐佐木明希、岸和水”），
  /// 拆开后任一部分对上演员名即算演员标签。名字比对先把“々”展开
  /// （佐々木 → 佐佐木）。
  List<DetailTag> _visibleTags(Drama drama) {
    final tags = _effectiveTags(drama);
    // 演员名集合：番号元数据与桥层结构化演员名并集（桥层回落
    // 时也要把演员标签藏掉，不与演员卡重复显示同一个人）。
    final castNames = <String>{
      for (final name in _codeMeta?.cast ?? const <String>[])
        _normalizeName(name),
      for (final name in _detail?.castNames ?? const <String>[])
        _normalizeName(name),
    };
    if (castNames.isEmpty) return tags;
    return tags.where((tag) {
      final parts = tag.name
          .split(RegExp(r'[、，,;；\s]+'))
          .where((s) => s.isNotEmpty);
      return !parts.any((p) => castNames.contains(_normalizeName(p)));
    }).toList();
  }

  /// 名字归一：去首尾空白；“々”展开成前一字。
  String _normalizeName(String name) {
    final out = StringBuffer();
    var prev = '';
    for (final ch in name.trim().split('')) {
      if (ch == '々' && prev.isNotEmpty) {
        out.write(prev);
      } else {
        out.write(ch);
        prev = ch;
      }
    }
    return out.toString();
  }

  Widget _overview(Drama drama) {
    final colors = Theme.of(context).colorScheme;
    final shown = _tmdbPosterDrama(drama);
    final visibleTags = _visibleTags(drama);
    final meta = [
      SourceSite.byId(drama.source).name,
      if (drama.episodes > 0) '共 ${drama.episodes} 集',
      if (drama.releaseStatus.isNotEmpty && drama.releaseStatus != 'unknown')
        drama.releaseLabel,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 92,
              height: 138,
              child: DramaCover(drama: shown, repository: widget.repository),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _showOriginTitle && _javdbOriginTitle.isNotEmpty
                        ? _javdbOriginTitle
                        : drama.title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_javdbOriginTitle.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const ValueKey('detail-title-translate'),
                        onPressed: () => setState(
                          () => _showOriginTitle = !_showOriginTitle,
                        ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(_showOriginTitle ? '还原' : '翻译'),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    meta.join(' · '),
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  if (drama.category.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        drama.category,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  if (drama.source == 'huangdou')
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        drama.vipStatus == null
                            ? 'VIP 状态待补齐'
                            : drama.vip
                            ? 'VIP 内容'
                            : '免费内容',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (_showCastRow(drama)) _castChipsRow(drama),
        const SizedBox(height: 12),
        _sourceSwitcher(drama),
        // 2026-12-02：显式播放源探测结果 + 在线线路（对齐 moytv
        // 详情页模式）：各源测试状态可见、可手动点选切换。
        _crossSiteSection(drama),
        _actressOnlineLinesSection(drama),
        if (drama.onlineDate.isNotEmpty ||
            drama.heat.isNotEmpty ||
            drama.views.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              [
                if (drama.onlineDate.isNotEmpty) '${drama.onlineDate} 上线',
                if (drama.heat.isNotEmpty) heatDisplayText(drama.heat),
                if (drama.views.isNotEmpty) '播放 ${drama.views}',
              ].join(' · '),
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
          ),
        if (visibleTags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 相关分类（2026-11-26 照 AvPlay 详情页 GenreSection
                // 的标题文案与分区摆法）：标题 + 胶囊横排，点胶囊
                // 进对应标签列表（原 _onTagPressed 行为不变）。
                const Text(
                  '相关分类',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in visibleTags.take(12))
                      ActionChip(
                        key: ValueKey('detail-tag-${tag.id}'),
                        label: Text(tag.name),
                        onPressed: () => _onTagPressed(drama, tag),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (_detail?.warning.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _detail!.warning,
              style: TextStyle(color: colors.error),
            ),
          ),
      ],
    );
  }

  Widget _seriesSelector(Drama drama) {
    final entries = hongguoSeriesEntries(
      drama,
      widget.store.seriesDramasFor(drama),
    );
    if (entries.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final notices = widget.store.following(drama.id)?.seriesSeasons ?? const {};
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('相关推荐', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in entries)
                ChoiceChip(
                  key: ValueKey('series-${entry.drama.id}'),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '${entry.label} · ${entry.drama.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (notices[entry.drama.id]?.read == false) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.fiber_new_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                        ],
                      ],
                    ),
                  ),
                  selected: entry.drama.id == drama.id,
                  onSelected: entry.drama.id == drama.id
                      ? null
                      : (_) => _openSeriesDrama(entry.drama),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 一张剧照的显示组件：JavDB 图床的图字节带 XOR 加密，走
/// JavdbImage 的解密路径（与 JavDB 封面/头像同一条，见
/// javdb_image.dart）；其余来源的剧照维持普通网络图（失败
/// 给深色占位，与此前一致）。
/// 网盘详情补图取数（DetailScreen 的 driveScrapeMetaLoader
/// 真实现，可单测）：先按条目 id 查本文件的刮削记录（记录
/// key 与 Drama.id 对齐），本文件没图再按番号查同番号已刮
/// 成的记录（跨文件夹复用，与刮削服务的同番号复用同一口
/// 径）；都没有回 null。只认带图的元数据（封面或剧照任一
/// 非空），空记录不当有；读库失败当作没有，不挡页面。
Future<ScrapedMeta?> driveScrapeMetaForDrama(
  ScrapeStore store,
  Drama drama,
) async {
  bool hasImages(ScrapedMeta? meta) =>
      meta != null && (meta.coverUrl.isNotEmpty || meta.stills.isNotEmpty);
  try {
    final own = await store.get(drama.id);
    if (hasImages(own?.meta)) return own!.meta;
    final avId = extractAvId(
      title: drama.title,
      id: drama.id,
      sourceId: drama.sourceId,
    );
    if (avId != null && avId.isNotEmpty) {
      // 按番号找带图的那条：findScrapedByCode 只回同番号第
      // 一条已刮记录（可能没图），这里走全量读自己筛带图的。
      final wanted = avId.toUpperCase();
      for (final record in (await store.all()).values) {
        if (record.status == 'scraped' &&
            record.code.toUpperCase() == wanted &&
            hasImages(record.meta)) {
          return record.meta;
        }
      }
    }
  } catch (_) {
    return null;
  }
  return null;
}

/// DramaDetail 没有 withBackdrop：全字段复制一份只换背景图。
DramaDetail detailWithBackdrop(DramaDetail detail, String backdrop) =>
    DramaDetail(
      detail.drama,
      detail.episodes,
      warning: detail.warning,
      backdrop: backdrop,
      stills: detail.stills,
      related: detail.related,
      tags: detail.tags,
      magnets: detail.magnets,
      extraInfo: detail.extraInfo,
      castNames: detail.castNames,
    );

Widget _detailStillImage(String url) {
  // 截帧剧照是本地文件（2026-11-30）：走文件图，读不到给
  // 同款深色占位。
  if (isFrameStillRef(url)) {
    return Image.file(
      File(url),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black26),
    );
  }
  if (javdbIsImageUrl(url)) {
    return JavdbImage(url: url, fit: BoxFit.cover);
  }
  return Image.network(
    url,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black26),
  );
}

/// 全部剧照页（详情页剧照区「全部 N >」的落点）：两列网格
/// 列全这部作品的剧照。
class _StillsAllPage extends StatelessWidget {
  const _StillsAllPage({required this.stills});

  final List<String> stills;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('剧照（${stills.length}）')),
      body: GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 16 / 10,
        ),
        itemCount: stills.length,
        itemBuilder: (context, index) => ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: _detailStillImage(stills[index]),
        ),
      ),
    );
  }
}
