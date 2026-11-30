import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_db_kind.dart';
import 'package:moyi/actress/actress_direct_db_import.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';

/// 2026-11-29 安卓版本适配批：.db/.db.gz 直导路＋识别魔数＋
/// 报错话术补齐＋清单/原生声明脚本核查。
///
/// 真 SQLite 校验（sqflite）在 flutter test 里跑不起来，直导
/// 器的校验口是可注入的：这里注入假校验，专钉解压/魔数/换库
/// 纪律这些纯 dart:io 的部分；真库校验口径由代码与 SQL 路
/// _validate 对齐（必备四表＋作品/地址计数），留真机验。
List<int> fakeDbBytes() => [
  ...actressDbSqliteMagicBytes,
  ...List<int>.filled(200, 7),
];

Future<Directory> tempDir() => Directory.systemTemp.createTemp('direct_db_');

void main() {
  group('识别：SQLite 魔数', () {
    test('裸 .db 文件认成 actressDb', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/lib.db');
      await f.writeAsBytes(fakeDbBytes());
      expect(await detectActressDbFileKind(f.path), ActressDbFileKind.actressDb);
    });

    test('.db.gz（gzip 包真库）认成 actressDb', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/lib.db.gz');
      await f.writeAsBytes(gzip.encode(fakeDbBytes()));
      expect(await detectActressDbFileKind(f.path), ActressDbFileKind.actressDb);
    });

    test('.sql.gz 文本不误判成二进制库', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/lib.sql.gz');
      await f.writeAsBytes(
        gzip.encode('CREATE TABLE videos (vod_id TEXT);'.codeUnits),
      );
      expect(await detectActressDbFileKind(f.path), ActressDbFileKind.actress);
    });

    test('普通文本认不出（unknown），不误伤', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/note.txt');
      await f.writeAsString('hello world');
      expect(await detectActressDbFileKind(f.path), ActressDbFileKind.unknown);
    });
  });

  group('直导器', () {
    ActressDirectDbImporter importerReturning(ActressDirectDbCounts counts) {
      return ActressDirectDbImporter(validator: (_) async => counts);
    }

    test('.db 直导成功：计数透传、换库、旧库进 .bak、临时文件清掉', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final src = File('${dir.path}/new.db');
      await src.writeAsBytes(fakeDbBytes());
      final dbPath = '${dir.path}/work.db';
      await File(dbPath).writeAsString('old-live-db');
      final importer = importerReturning((
        videos: 10,
        actresses: 3,
        playUrls: 12,
        covers: 9,
        avatars: 2,
      ));
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue);
      expect(result.videos, 10);
      expect(result.playUrls, 12);
      expect(await File(dbPath).readAsBytes(), fakeDbBytes());
      expect(await File('$dbPath.bak').readAsString(), 'old-live-db');
      expect(await File('$dbPath.importing').exists(), isFalse);
    });

    test('.db.gz 解压直导成功', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final src = File('${dir.path}/new.db.gz');
      await src.writeAsBytes(gzip.encode(fakeDbBytes()));
      final dbPath = '${dir.path}/work.db';
      final importer = importerReturning((
        videos: 1,
        actresses: 1,
        playUrls: 1,
        covers: 0,
        avatars: 0,
      ));
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue);
      expect(await File(dbPath).readAsBytes(), fakeDbBytes());
      expect(result.warnings, contains('导入的库里没有封面'));
    });

    test('解压出来不是 SQLite 本体：损坏口径拒收、原库不动、校验不跑', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final src = File('${dir.path}/fake.db.gz');
      await src.writeAsBytes(gzip.encode('not a database'.codeUnits));
      final dbPath = '${dir.path}/work.db';
      await File(dbPath).writeAsString('live');
      var validatorCalled = false;
      final importer = ActressDirectDbImporter(
        validator: (_) async {
          validatorCalled = true;
          return (videos: 1, actresses: 1, playUrls: 1, covers: 1, avatars: 1);
        },
      );
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
      expect(validatorCalled, isFalse);
      expect(await File(dbPath).readAsString(), 'live');
    });

    test('头部就截断的 .gz：解压不出完整魔数，损坏口径拒收', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final full = gzip.encode(fakeDbBytes());
      final src = File('${dir.path}/cut.db.gz');
      // 只剩 gzip 头一小截：解码器对截断是静默容忍的（本 SDK
      // 实测），解压出的字节不足 16、魔数对不上，在魔数复核
      // 这一步就被拦下。
      await src.writeAsBytes(full.sublist(0, 12));
      final importer = importerReturning((
        videos: 1,
        actresses: 1,
        playUrls: 1,
        covers: 1,
        avatars: 1,
      ));
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: '${dir.path}/work.db',
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
    });

    test('校验读不动库（非 StateError，如坏页 DatabaseException）：损坏口径', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final src = File('${dir.path}/torn.db');
      await src.writeAsBytes(fakeDbBytes());
      final importer = ActressDirectDbImporter(
        validator: (_) async =>
            throw Exception('DatabaseException: database disk image is malformed'),
      );
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: '${dir.path}/work.db',
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
    });

    test('校验不过（StateError 中文）：原样带出、原库不动', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final src = File('${dir.path}/empty.db');
      await src.writeAsBytes(fakeDbBytes());
      final dbPath = '${dir.path}/work.db';
      await File(dbPath).writeAsString('live');
      final importer = ActressDirectDbImporter(
        validator: (_) async => throw StateError('导入的库里没有作品'),
      );
      final result = await importer.importFile(
        sourcePath: src.path,
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('导入的库里没有作品'));
      expect(await File(dbPath).readAsString(), 'live');
      expect(await File('$dbPath.importing').exists(), isFalse);
    });

    test('源文件不存在：中文读不到，不崩', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final importer = importerReturning((
        videos: 1,
        actresses: 1,
        playUrls: 1,
        covers: 1,
        avatars: 1,
      ));
      final result = await importer.importFile(
        sourcePath: '${dir.path}/gone.db.gz',
        dbPath: '${dir.path}/work.db',
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('读取所选文件失败'));
    });
  });

  group('话术补齐（friendlySqlImportError）', () {
    String friendly(String raw) =>
        ActressDbTaskController.friendlySqlImportError(raw);

    test('ZLibException 翻成损坏口径', () {
      expect(
        friendly('ZLibException: invalid distance code'),
        actressSqlFileDamagedMessage,
      );
    });

    test('Permission denied 带去哪开权限的指引', () {
      final text = friendly(
        'FileSystemException: Cannot open file, path = \'/x\' '
        '(OS Error: Permission denied, errno = 13)',
      );
      expect(text, contains('所有文件访问权限'));
      expect(text, isNot(contains('Permission denied')));
    });

    test('泛 FileSystemException 泛化中文', () {
      expect(
        friendly('FileSystemException: Cannot copy file'),
        contains('读取或写入文件失败'),
      );
    });

    test('TimeoutException 翻中文', () {
      expect(friendly('TimeoutException after 0:00:30'), contains('超时'));
    });

    test('原有三类口径不变', () {
      expect(friendly('FormatException: bad'), actressSqlFileDamagedMessage);
      expect(friendly('no space left on device'), contains('存储空间不足'));
      expect(
        friendly('Bad state: 缺表：videos，不是女优库'),
        '缺表：videos，不是女优库',
      );
    });
  });

  group('绑定授权口径（requestPermission 回 bool，与凡人对齐）', () {
    test('授权入口打开成功回 true', () async {
      final bind = ActressMytvBind(
        requestAllFilesAccess: () async => true,
      );
      expect(await bind.requestPermission(), isTrue);
    });

    test('授权入口打不开回 false', () async {
      final bind = ActressMytvBind(
        requestAllFilesAccess: () async => false,
      );
      expect(await bind.requestPermission(), isFalse);
    });

    test('opener 抛错也回 false、不许崩', () async {
      final bind = ActressMytvBind(
        requestAllFilesAccess: () async => throw StateError('no activity'),
      );
      expect(await bind.requestPermission(), isFalse);
    });
  });

  group('清单与原生声明（脚本核查原文）', () {
    test('清单：旧版存储权限带 maxSdkVersion=28、高版本机制齐全', () async {
      final manifest = await File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsString();
      expect(
        manifest,
        contains(
          'android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="28"',
        ),
      );
      expect(
        manifest,
        contains(
          'android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"',
        ),
      );
      expect(manifest, contains('android.permission.MANAGE_EXTERNAL_STORAGE'));
      expect(manifest, contains('android.permission.FOREGROUND_SERVICE_DATA_SYNC'));
      expect(manifest, contains('android.permission.POST_NOTIFICATIONS'));
      expect(manifest, contains('foregroundServiceType="dataSync|mediaPlayback"'));
    });

    test('原生：低版本绑定分支（旧权限查询＋详情页兜底）存在', () async {
      final kotlin = await File(
        'android/app/src/main/kotlin/moyi/MainActivity.kt',
      ).readAsString();
      expect(kotlin, contains('isExternalStorageManager'));
      expect(kotlin, contains('WRITE_EXTERNAL_STORAGE'));
      expect(kotlin, contains('ACTION_APPLICATION_DETAILS_SETTINGS'));
      expect(kotlin, contains('ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION'));
    });
  });
}
