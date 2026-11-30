import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/resume_playback.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全影片记忆播放验收：统一断点存储的政策与逐面键形。
/// 各播放面（站内剧集/演员库/网盘直达/磁力/挂载库/红果）落盘时
/// 用的正是这里验的键形与读写口——面内接线由各面回归组覆盖，
/// 这里钉住「存一半读得回、看完清掉、直播不记」的存储事实。
Future<LocalStore> newStore() async {
  SharedPreferences.setMockInitialValues({});
  return LocalStore(await SharedPreferences.getInstance());
}

void main() {
  group('片尾政策（纯函数）', () {
    test('95% 是看完线：以下不算、达到即算', () {
      expect(resumeIsFinished(94.9, 100), isFalse);
      expect(resumeIsFinished(95, 100), isTrue);
      expect(resumeIsFinished(100, 100), isTrue);
    });

    test('时长未知不判完', () {
      expect(resumeIsFinished(100, 0), isFalse);
      expect(resumeIsFinished(100, -5), isFalse);
    });

    test('起播位置：中途原样、看完归 0、只剩尾巴归 0', () {
      expect(resumeStartFrom(300, 600), 300);
      expect(resumeStartFrom(580, 600), 0); // 96.7% 已看完
      expect(resumeStartFrom(18.5, 20), 0); // 剩 1.5 秒，不假续
      expect(resumeStartFrom(0, 600), 0);
      expect(resumeStartFrom(120, 0), 120); // 时长未知照常续
    });

    test('键形：来源|作品|集号，直播源被排除', () {
      expect(resumeScopeId('hongguo', 'd1'), 'hongguo|d1');
      expect(resumePointKey('hongguo|d1', 3), 'hongguo|d1|ep:3');
      expect(resumeScopeExcluded('live'), isTrue);
      expect(resumeScopeExcluded('hongguo'), isFalse);
    });
  });

  group('断点存储往返（逐面键形）', () {
    test('站内剧集：播一半退出，重开同集续上', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 3,
        position: 300,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 3,
        ),
        300,
      );
      // 换一部/换一集都读不到这条。
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 4,
        ),
        0,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-2',
          episodeNumber: 3,
        ),
        0,
      );
    });

    test('分集独立：看第 2 集不冲掉第 1 集的断点（旧单条历史的病）', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 300,
        duration: 600,
      );
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 2,
        position: 180,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 1,
        ),
        300,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 2,
        ),
        180,
      );
    });

    test('演员库/网盘直达：宿主作用域存、按宿主读得回（临时 id 不进键）', () async {
      final store = await newStore();
      // 115 直达与磁力 P2P 的 detail.id 是临时拼的，播放器按宿主
      // 作用域（番号作品）写点；重开时详情页按同一作用域查点。
      final hostScope = resumeScopeId('nvku', 'ABC-123');
      await store.saveResumePointForScope(
        hostScope,
        1,
        position: 1500,
        duration: 3600,
        source: 'pan115',
      );
      expect(store.resumeStartForScope(hostScope, 1), 1500);
      expect(
        store.resumeStartFor(
          source: 'nvku',
          workId: 'ABC-123',
          episodeNumber: 1,
        ),
        1500,
      );
    });

    test('挂载库：作用域＝mounted|挂载路径|行键，三路同键', () async {
      final store = await newStore();
      const scope = 'mounted|/storage/MYTV/db/extra.db|row-42';
      await store.saveResumePointForScope(
        scope,
        2,
        position: 240,
        duration: 900,
      );
      expect(store.resumeStartForScope(scope, 2), 240);
      expect(store.resumeStartForScope(scope, 1), 0);
    });

    test('红果短剧：feed 落盘的点，播放页按同键读得回', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'hongguo',
        workId: 'hg-9',
        episodeNumber: 5,
        position: 45,
        duration: 90,
      );
      expect(
        store.resumeStartFor(
          source: 'hongguo',
          workId: 'hg-9',
          episodeNumber: 5,
        ),
        45,
      );
    });

    test('断点真落盘：换一个 Store 实例（模拟重启）照样读回', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final first = LocalStore(prefs);
      await first.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 111,
        duration: 222,
      );
      final second = LocalStore(prefs);
      expect(
        second.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 1,
        ),
        111,
      );
    });
  });

  group('片尾清除', () {
    test('先存一半、再存到 96%：断点清掉，下次从头', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 300,
        duration: 600,
      );
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 580,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 1,
        ),
        0,
      );
      // 清的是这一集，下一集自己的断点照常记。
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 2,
        position: 60,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 2,
        ),
        60,
      );
    });

    test('直接存满格（自然播完的 completed 后保存）同样清', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 600,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 1,
        ),
        0,
      );
    });

    test('clearResumePoint 显式清点', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
        position: 300,
        duration: 600,
      );
      await store.clearResumePoint(
        source: 'site-a',
        workId: 'drama-1',
        episodeNumber: 1,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-1',
          episodeNumber: 1,
        ),
        0,
      );
    });

    test('短片只剩尾巴：存了也读 0（读侧政策兜底）', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'site-a',
        workId: 'short-1',
        episodeNumber: 1,
        position: 18.5,
        duration: 20,
      );
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'short-1',
          episodeNumber: 1,
        ),
        0,
      );
    });
  });

  group('直播不记', () {
    test('直播来源存了也读 0', () async {
      final store = await newStore();
      await store.saveResumePoint(
        source: 'live',
        workId: 'channel-1',
        episodeNumber: 1,
        position: 300,
        duration: 600,
      );
      expect(
        store.resumeStartFor(
          source: 'live',
          workId: 'channel-1',
          episodeNumber: 1,
        ),
        0,
      );
      await store.saveResumePointForScope(
        'live|channel-1',
        1,
        position: 300,
        duration: 600,
        source: 'live',
      );
      expect(store.resumeStartForScope('live|channel-1', 1, source: 'live'), 0);
    });
  });

  group('容量上限', () {
    test('超过 500 条淘汰最旧、总数钉在 500', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      for (var i = 1; i <= 501; i++) {
        await store.saveResumePoint(
          source: 'site-a',
          workId: 'drama-$i',
          episodeNumber: 1,
          position: 100,
          duration: 600,
        );
        // 让 updatedAt 毫秒戳拉开，淘汰序可断言。
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      // 断点与其它本地字段同走 LocalSnapshot 总包落盘。
      final snapshotRaw = prefs.getString('localSnapshot.v1');
      expect(snapshotRaw, isNotNull);
      final snapshot = jsonDecode(snapshotRaw!) as Map<String, dynamic>;
      final values = snapshot['values'] as Map<String, dynamic>;
      final raw = values['resumePoints'] as String?;
      expect(raw, isNotNull);
      final data = jsonDecode(raw!) as Map<String, dynamic>;
      expect(data.length, 500);
      // 最新的一条必须还在。
      expect(
        store.resumeStartFor(
          source: 'site-a',
          workId: 'drama-501',
          episodeNumber: 1,
        ),
        100,
      );
    });
  });
}
