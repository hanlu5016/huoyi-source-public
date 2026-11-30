import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyi/cloud_drive/cloud_credential_store.dart';
import 'package:moyi/cloud_drive/cloud_drive_engine.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:moyi/models.dart';
import 'package:moyi/playback_sniffer.dart';
import 'package:moyi/track_selection.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假网盘：直链按文件名拼（同目录同基名可验 VobSub 配对改写）。
class _FakeProvider implements CloudDriveProvider {
  @override
  String get id => 'pan115';
  @override
  String get displayName => '115网盘';
  @override
  String get appName => '115 App';
  @override
  String get rootFolderId => '0';

  @override
  void Function(String, CloudCredentials)? onCredentialsRefreshed;

  @override
  void Function(String, String)? onSessionExpired;

  final Map<String, List<CloudDriveFile>> folders = {};

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) =>
      throw UnimplementedError();

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) => throw UnimplementedError();

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    return CloudFolderPage(
      files: folders[folderId] ?? const [],
      hasMore: false,
    );
  }

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async {
    final all = folders[folderId] ?? const [];
    return all.where((f) => f.name.contains(keyword)).toList();
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    return CloudDirectLink(
      url: 'https://cdn.example.com/files/${file.name}',
      headers: const {'Cookie': 'UID=x'},
    );
  }

  @override
  Future<String> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentFolderId,
    String name,
  ) => throw UnimplementedError();

  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId,
  ) => throw UnimplementedError();
}

CloudDriveFile _file(
  String id,
  String name, {
  CloudFileKind kind = CloudFileKind.video,
}) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: false,
  kind: kind,
  sizeBytes: 100 * 1024 * 1024,
  durationSeconds: 1800,
);

void main() {
  group('登记层：三张小表认 sub/idx', () {
    test('格式推断白名单：sub/idx（含查询串与大写）', () {
      expect(inferSubtitleFormat('https://a/b/movie.sub'), 'sub');
      expect(inferSubtitleFormat('https://a/b/movie.idx?token=1'), 'idx');
      expect(inferSubtitleFormat('https://a/b/MOVIE.SUB'), 'sub');
      expect(inferSubtitleFormat('https://a/b/movie.srt'), 'srt');
      expect(inferSubtitleFormat('https://a/b/movie.txt'), '');
    });

    test('parseSubtitleSources：.sub 地址归一出 format=sub', () {
      final subs = parseSubtitleSources([
        'https://cdn.example.com/files/Movie.sub',
        {'url': 'https://cdn.example.com/files/Movie.idx'},
      ]);
      expect(subs, hasLength(2));
      expect(subs[0].format, 'sub');
      expect(subs[1].format, 'idx');
    });

    test('网盘扩展名表：idx 归字幕类', () {
      expect(kindFromExtension('Movie.idx'), CloudFileKind.subtitle);
      expect(kindFromExtension('Movie.sub'), CloudFileKind.subtitle);
      expect(
        classifyCloudFile(name: 'Movie.idx', isFolder: false),
        CloudFileKind.subtitle,
      );
    });

    test('网页嗅探：Dart 正则与注入脚本都认 .sub', () {
      expect(MediaSniffer.isAuxUrl('https://a/b/movie.sub'), isTrue);
      expect(
        MediaSniffer.extractAuxFromText(
          'var s = "https://a/b/movie.sub?token=9";',
        ),
        ['https://a/b/movie.sub?token=9'],
      );
      expect(MediaSniffer.probeScript, contains('vtt|ass|srt|sub'));
      final service = SnifferService();
      expect(service.addAux('https://a/b/movie.sub'), isTrue);
      expect(service.auxiliary, ['https://a/b/movie.sub']);
    });
  });

  group('MicroDVD 样本管线（登记→选择→递交判定）', () {
    // 合法 MicroDVD 文本样本：{起帧}{止帧}文本，| 为换行标记。
    const sample = '{100}{200}你好，世界\n'
        '{250}{380}第二句|换行继续\n'
        '{400}{520}第三句\n';

    test('样本是合法帧基文本', () async {
      final dir = await Directory.systemTemp.createTemp('microdvd_sample');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/Movie.sub');
      await file.writeAsString(sample);
      final lines = (await file.readAsString()).trim().split('\n');
      expect(lines, hasLength(3));
      final frameLine = RegExp(r'^\{\d+\}\{\d+\}.+');
      for (final line in lines) {
        expect(frameLine.hasMatch(line), isTrue, reason: line);
      }
    });

    test('单 .sub 走完管线：归一→默认选中→无配对原样递交', () {
      final subs = parseSubtitleSources([
        'https://cdn.example.com/files/Movie.sub',
      ]);
      expect(subs.single.format, 'sub');
      expect(subtitleRequiresMpv(subs.single), isTrue);
      final index = chooseDefaultSubtitle(subs);
      expect(index, 0);
      // 没有同名 .idx：真 MicroDVD 按文本路原样递交，绝不改成 idx。
      final deliver = mpvDeliverySource(subs[index], subs);
      expect(deliver.url, 'https://cdn.example.com/files/Movie.sub');
      expect(deliver.format, 'sub');
    });
  });

  group('VobSub 配对改写（递交 MPV 前）', () {
    const sub = SubtitleSource(
      url: 'https://cdn.example.com/files/Movie.sub',
      name: 'Movie.sub',
      format: 'sub',
    );
    const idx = SubtitleSource(
      url: 'https://cdn.example.com/files/Movie.idx',
      name: 'Movie.idx',
      format: 'idx',
    );

    test('有同名 .idx：改递 idx，name/lang 沿用原条目', () {
      final deliver = mpvDeliverySource(sub, const [sub, idx]);
      expect(deliver.url, idx.url);
      expect(deliver.format, 'idx');
      expect(deliver.name, 'Movie.sub');
    });

    test('无 idx：原样递 .sub（MicroDVD 不误改）', () {
      expect(mpvDeliverySource(sub, const [sub]).url, sub.url);
    });

    test('异名 idx／异目录 idx 都不配对', () {
      const otherIdx = SubtitleSource(
        url: 'https://cdn.example.com/files/Other.idx',
        format: 'idx',
      );
      const farIdx = SubtitleSource(
        url: 'https://cdn.example.com/other/Movie.idx',
        format: 'idx',
      );
      expect(mpvDeliverySource(sub, const [sub, otherIdx]).url, sub.url);
      expect(mpvDeliverySource(sub, const [sub, farIdx]).url, sub.url);
    });

    test('非 .sub 不改写；直接选 idx 时原样递 idx', () {
      const srt = SubtitleSource(
        url: 'https://cdn.example.com/files/Movie.srt',
        format: 'srt',
      );
      expect(mpvDeliverySource(srt, const [srt, idx]).url, srt.url);
      expect(mpvDeliverySource(idx, const [sub, idx]).url, idx.url);
      expect(subtitleRequiresMpv(idx), isTrue);
      expect(subtitleRequiresMpv(srt), isFalse);
    });

    test('format 缺失时按地址推断同样配对', () {
      const bareSub = SubtitleSource(
        url: 'https://cdn.example.com/files/Movie.sub',
      );
      const bareIdx = SubtitleSource(
        url: 'https://cdn.example.com/files/Movie.idx',
      );
      final deliver = mpvDeliverySource(bareSub, const [bareSub, bareIdx]);
      expect(deliver.url, bareIdx.url);
    });
  });

  group('网盘同名配对挂载', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late _FakeProvider fake;
    late CloudDriveEngine engine;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final credentialStore = CloudCredentialStore(prefs);
      await credentialStore.save(
        'pan115',
        const CloudCredentials(fields: {'cookie': 'UID=x'}, savedAtMs: 1),
      );
      fake = _FakeProvider();
      fake.folders['0'] = [
        _file('mv1', 'Movie.mp4'),
        _file('s1', 'Movie.srt', kind: CloudFileKind.subtitle),
        _file('s2', 'Movie.sub', kind: CloudFileKind.subtitle),
        _file('s3', 'Movie.idx', kind: CloudFileKind.subtitle),
        _file('s4', 'Other.srt', kind: CloudFileKind.subtitle),
        _file('s5', 'Movie.chs.srt', kind: CloudFileKind.subtitle),
        _file('mv2', 'Plain.mp4'),
      ];
      engine = CloudDriveEngine(
        credentialStore: credentialStore,
        httpClient: MockClient((_) async => http.Response('', 200)),
        showSuspectedAds: () => false,
        providers: {'pan115': fake},
      );
    });

    Future<PlaybackPlan> resolveByTitle(String title) async {
      final page = await engine.catalog(
        source: 'cloud:pan115',
        page: 1,
        query: '',
        category: '',
      );
      final card = page.items.firstWhere((d) => d.title == title);
      final detail = await engine.detail(card);
      return engine.resolve(card, detail.episodes.first);
    }

    test('播视频自动带同名字幕：srt/sub/idx 全挂，异名与语言后缀形不挂', () async {
      final plan = await resolveByTitle('Movie.mp4');
      expect(
        plan.subs.map((s) => s.name),
        ['Movie.srt', 'Movie.sub', 'Movie.idx'],
      );
      expect(plan.subs.map((s) => s.format), ['srt', 'sub', 'idx']);
      expect(
        plan.subs.map((s) => s.url),
        [
          'https://cdn.example.com/files/Movie.srt',
          'https://cdn.example.com/files/Movie.sub',
          'https://cdn.example.com/files/Movie.idx',
        ],
      );
      // 现行默认选择口径直接作用于挂载结果（菜单同源可切）。
      expect(chooseDefaultSubtitle(plan.subs), 0);
      // 挂载结果进递交层：选中 .sub 时配对改写到同名 .idx。
      final subSource = plan.subs.firstWhere((s) => s.format == 'sub');
      expect(
        mpvDeliverySource(subSource, plan.subs).url,
        'https://cdn.example.com/files/Movie.idx',
      );
    });

    test('无同名字幕的视频：subs 为空、播放不受影响', () async {
      final plan = await resolveByTitle('Plain.mp4');
      expect(plan.url, 'https://cdn.example.com/files/Plain.mp4');
      expect(plan.subs, isEmpty);
    });
  });
}
