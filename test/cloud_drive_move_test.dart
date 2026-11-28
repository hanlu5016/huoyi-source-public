import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyi/cloud_drive/cloud_credential_store.dart';
import 'package:moyi/cloud_drive/cloud_drive_engine.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_provider_139.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 五家建夹/移动的夹具验（2026-11-28 二轮「补上移动」）：
/// 只验请求构造（地址/头/表单/JSON 体）、返回解析与错误路，
/// 不连真网。真账号实移逐家待真机验，报告里逐家点名。
http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

CloudCredentials _creds(Map<String, String> fields) =>
    CloudCredentials(fields: fields, savedAtMs: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('115 webapi 建夹/移动', () {
    final creds = _creds({'cookie': 'UID=1; CID=2; SEID=3'});

    test('建夹：POST files/add 表单 pid/name，解析 data.cid', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({
          'state': true,
          'data': {'cid': '555'},
        });
      });
      final id = await Pan115Provider().createFolder(
        client,
        creds,
        '0',
        '电影',
      );
      expect(id, '555');
      expect(captured.url.toString(), 'https://webapi.115.com/files/add');
      expect(captured.method, 'POST');
      final form = Uri.splitQueryString(captured.body);
      expect(form['pid'], '0');
      expect(form['name'], '电影');
      expect(captured.headers['Cookie'], contains('UID=1'));
    });

    test('移动：POST files/move 表单 fid/pid', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'state': true});
      });
      const file = CloudDriveFile(
        id: 'f100',
        name: 'a.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await Pan115Provider().moveFile(client, creds, file, '555');
      expect(captured.url.toString(), 'https://webapi.115.com/files/move');
      final form = Uri.splitQueryString(captured.body);
      expect(form['fid'], 'f100');
      expect(form['pid'], '555');
    });

    test('建夹失败：state=false 抛中文错', () async {
      final client = MockClient(
        (_) async => _json({'state': false, 'error': '目录已存在'}),
      );
      await expectLater(
        Pan115Provider().createFolder(client, creds, '0', '电影'),
        throwsA(isA<CloudDriveException>()),
      );
    });
  });

  group('夸克 drive-pc 建夹/移动', () {
    final creds = _creds({'cookie': 'k1=v1'});

    test('建夹：POST file JSON pdir_fid/file_name，解析 data.fid', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({
          'status': 200,
          'code': 0,
          'data': {'fid': 'q123'},
        });
      });
      final id = await QuarkProvider().createFolder(client, creds, '0', '电影');
      expect(id, 'q123');
      expect(captured.url.path, '/1/clouddrive/file');
      expect(captured.url.queryParameters['pr'], 'ucpro');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['pdir_fid'], '0');
      expect(body['file_name'], '电影');
      expect(captured.headers['Cookie'], 'k1=v1');
    });

    test('移动：POST file/move JSON action_type/filelist/to_pdir_fid', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'status': 200, 'code': 0});
      });
      const file = CloudDriveFile(
        id: 'f9',
        name: 'b.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await QuarkProvider().moveFile(client, creds, file, 'q123');
      expect(captured.url.path, '/1/clouddrive/file/move');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['action_type'], 1);
      expect(body['filelist'], ['f9']);
      expect(body['to_pdir_fid'], 'q123');
    });

    test('移动失败：status 非 200 抛中文错', () async {
      final client = MockClient(
        (_) async => _json({'status': 500, 'message': '参数错误'}),
      );
      const file = CloudDriveFile(
        id: 'f9',
        name: 'b.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await expectLater(
        QuarkProvider().moveFile(client, creds, file, 'q123'),
        throwsA(isA<CloudDriveException>()),
      );
    });
  });

  group('百度 xpan 建夹/移动', () {
    final creds = _creds({'cookie': 'BDUSS=x'});

    test('建夹：POST method=create 表单 path/isdir，返回路径即 id', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'errno': 0, 'fs_id': 987});
      });
      final id = await BaiduProvider().createFolder(client, creds, '/', '电影');
      expect(id, '/电影');
      expect(captured.url.queryParameters['method'], 'create');
      final form = Uri.splitQueryString(captured.body);
      expect(form['path'], '/电影');
      expect(form['isdir'], '1');
    });

    test('建夹子目录：父路径拼接', () async {
      final client = MockClient((_) async => _json({'errno': 0}));
      final id = await BaiduProvider().createFolder(
        client,
        creds,
        '/片子',
        '电影',
      );
      expect(id, '/片子/电影');
    });

    test('移动：filemanager opera=move，filelist 按路径组装', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'errno': 0});
      });
      const file = CloudDriveFile(
        id: '12345',
        name: 'a.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
        extra: {'path': '/片子/a.mp4'},
      );
      await BaiduProvider().moveFile(client, creds, file, '/电影');
      expect(captured.url.queryParameters['method'], 'filemanager');
      expect(captured.url.queryParameters['opera'], 'move');
      final form = Uri.splitQueryString(captured.body);
      final list = jsonDecode(form['filelist']!) as List;
      expect(list.single, {
        'path': '/片子/a.mp4',
        'dest': '/电影',
        'newname': 'a.mp4',
      });
    });

    test('移动失败：errno 非 0 抛中文错；缺路径也抛', () async {
      final client = MockClient(
        (_) async => _json({'errno': -6, 'errmsg': '未登录'}),
      );
      const file = CloudDriveFile(
        id: '12345',
        name: 'a.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
        extra: {'path': '/片子/a.mp4'},
      );
      await expectLater(
        BaiduProvider().moveFile(client, creds, file, '/电影'),
        throwsA(isA<CloudDriveException>()),
      );
      const noPath = CloudDriveFile(
        id: '1',
        name: 'x.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await expectLater(
        BaiduProvider().moveFile(client, creds, noPath, '/电影'),
        throwsA(isA<CloudDriveException>()),
      );
    });
  });

  group('阿里 OpenAPI 建夹/移动', () {
    final creds = _creds({
      'access_token': 'tok',
      'refresh_token': 'rtok',
      'drive_id': 'drv1',
    });

    test('建夹：POST openFile/create 带 Bearer 与 folder 体，解析 file_id', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'file_id': 'a1', 'type': 'folder'});
      });
      final id = await AliyunProvider().createFolder(
        client,
        creds,
        'root',
        '电影',
      );
      expect(id, 'a1');
      expect(captured.url.path, '/adrive/v1.0/openFile/create');
      expect(captured.headers['Authorization'], 'Bearer tok');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['drive_id'], 'drv1');
      expect(body['parent_file_id'], 'root');
      expect(body['name'], '电影');
      expect(body['type'], 'folder');
    });

    test('移动：POST openFile/move 同盘目标', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'file_id': 'f7'});
      });
      const file = CloudDriveFile(
        id: 'f7',
        name: 'c.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await AliyunProvider().moveFile(client, creds, file, 'a1');
      expect(captured.url.path, '/adrive/v1.0/openFile/move');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['file_id'], 'f7');
      expect(body['to_drive_id'], 'drv1');
      expect(body['to_parent_file_id'], 'a1');
    });
  });

  group('移动云盘 hcy 建夹/移动', () {
    final creds = _creds({'authorization': 'Basic abc'});

    test('建夹：POST hcy/file/create type=folder，解析 data.fileId', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({
          'success': true,
          'code': '000000',
          'data': {'fileId': 'n139f', 'name': '电影', 'type': 'folder'},
        });
      });
      final id = await Yun139Provider().createFolder(client, creds, '/', '电影');
      expect(id, 'n139f');
      expect(captured.url.host, 'personal-kd-njs.yun.139.com');
      expect(captured.url.path, '/hcy/file/create');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['parentFileId'], '/');
      expect(body['name'], '电影');
      expect(body['type'], 'folder');
      expect(captured.headers['Authorization'], 'Basic abc');
    });

    test('移动：POST hcy/file/batchMove fileIds+toParentFileId', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return _json({'success': true, 'code': '000000'});
      });
      const file = CloudDriveFile(
        id: 'm5',
        name: 'd.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await Yun139Provider().moveFile(client, creds, file, 'n139f');
      expect(captured.url.path, '/hcy/file/batchMove');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['fileIds'], ['m5']);
      expect(body['toParentFileId'], 'n139f');
    });

    test('移动失败：success=false 抛中文错', () async {
      final client = MockClient(
        (_) async => _json({'success': false, 'message': '文件不存在'}),
      );
      const file = CloudDriveFile(
        id: 'm5',
        name: 'd.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      await expectLater(
        Yun139Provider().moveFile(client, creds, file, 'n139f'),
        throwsA(isA<CloudDriveException>()),
      );
    });
  });

  group('引擎归档移动（内存假盘）', () {
    test('建夹＋真移＋幂等；文件夹与未知卡不动', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CloudCredentialStore(prefs);
      await store.save(
        'pan115',
        CloudCredentials(fields: {'cookie': 'UID=x'}, savedAtMs: 1),
      );
      final mem = _MemProvider();
      mem.folders['0'] = [
        const CloudDriveFile(
          id: 'f1',
          name: 'SSIS-001.mp4',
          isFolder: false,
          kind: CloudFileKind.video,
          sizeBytes: 100 * 1024 * 1024,
          durationSeconds: 1800,
        ),
        const CloudDriveFile(
          id: 'd1',
          name: '杂物',
          isFolder: true,
          kind: CloudFileKind.folder,
        ),
      ];
      final engine = CloudDriveEngine(
        credentialStore: store,
        httpClient: MockClient((_) async => http.Response('', 200)),
        showSuspectedAds: () => false,
        providers: {'pan115': mem},
      );
      // 先经目录把卡片喂进引擎文件缓存。
      await engine.catalog(
        source: 'cloud:pan115',
        page: 1,
        query: '',
        category: cloudDriveAllCategory,
      );

      final moved = await engine.moveFileToCategoryFolder(
        providerId: 'pan115',
        dramaId: 'pan115:f1',
        category: '有码',
      );
      expect(moved, isTrue);
      expect(mem.moveLog, ['f1->newfolder1']);
      expect(
        mem.folders['newfolder1']!.map((f) => f.id),
        contains('f1'),
      );
      expect(mem.folders['0']!.map((f) => f.id), isNot(contains('f1')));

      // 幂等：再跑一次，已在目标夹 → 算成且不重复移。
      final again = await engine.moveFileToCategoryFolder(
        providerId: 'pan115',
        dramaId: 'pan115:f1',
        category: '有码',
      );
      expect(again, isTrue);
      expect(mem.moveLog.length, 1);

      // 文件夹卡不移、未知卡不移。
      expect(
        await engine.moveFileToCategoryFolder(
          providerId: 'pan115',
          dramaId: 'pan115:d1',
          category: '有码',
        ),
        isFalse,
      );
      expect(
        await engine.moveFileToCategoryFolder(
          providerId: 'pan115',
          dramaId: 'pan115:nope',
          category: '有码',
        ),
        isFalse,
      );
      expect(mem.moveLog.length, 1);
    });
  });
}

/// 内存假盘：文件夹树＋建夹/移动记账（引擎级归档测试用）。
class _MemProvider implements CloudDriveProvider {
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
  final List<String> moveLog = [];
  var _seq = 0;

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
  ) async => CloudFolderPage(
    files: folders[folderId] ?? const [],
    hasMore: false,
  );

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async => const [];

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) => throw UnimplementedError();

  @override
  Future<String> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentFolderId,
    String name,
  ) async {
    final id = 'newfolder${++_seq}';
    folders.putIfAbsent(parentFolderId, () => []).add(
      CloudDriveFile(
        id: id,
        name: name,
        isFolder: true,
        kind: CloudFileKind.folder,
      ),
    );
    folders[id] = [];
    return id;
  }

  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId,
  ) async {
    moveLog.add('${file.id}->$targetFolderId');
    for (final list in folders.values) {
      list.removeWhere((f) => f.id == file.id);
    }
    folders.putIfAbsent(targetFolderId, () => []).add(file);
  }
}
