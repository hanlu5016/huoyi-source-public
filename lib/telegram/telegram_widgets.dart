import 'dart:io';

import 'package:flutter/material.dart';

import 'telegram_service.dart';

/// 按 TDLib 文件 id 取小图的底座：下载完成前/失败都走占位，
/// 同一文件在服务层只下一次。
class _TelegramFileLoader extends StatefulWidget {
  const _TelegramFileLoader({
    required this.fileId,
    required this.service,
    required this.builder,
  });

  final int? fileId;
  final TelegramService service;
  final Widget Function(String? path) builder;

  @override
  State<_TelegramFileLoader> createState() => _TelegramFileLoaderState();
}

class _TelegramFileLoaderState extends State<_TelegramFileLoader> {
  Future<String?>? _future;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(_TelegramFileLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileId != widget.fileId) _start();
  }

  void _start() {
    final id = widget.fileId;
    _future = id == null
        ? Future<String?>.value(null)
        : widget.service.downloadSmallFile(id);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _future,
      builder: (context, snapshot) => widget.builder(snapshot.data),
    );
  }
}

/// 圆形头像：有图用图，没图用首字占位。
class TelegramFileAvatar extends StatelessWidget {
  const TelegramFileAvatar({
    super.key,
    required this.fileId,
    required this.label,
    required this.service,
    this.radius = 22,
  });

  final int? fileId;
  final String label;
  final TelegramService service;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final letter = label.isNotEmpty ? label.characters.first : '电';
    return _TelegramFileLoader(
      fileId: fileId,
      service: service,
      builder: (path) {
        if (path != null) {
          return CircleAvatar(
            radius: radius,
            backgroundImage: FileImage(File(path)),
          );
        }
        return CircleAvatar(radius: radius, child: Text(letter));
      },
    );
  }
}

/// 矩形封面/缩略图：有图铺满，没图给电影图标占位。
class TelegramFileImage extends StatelessWidget {
  const TelegramFileImage({
    super.key,
    required this.fileId,
    required this.service,
    this.width = 112,
    this.height = 72,
  });

  final int? fileId;
  final TelegramService service;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return _TelegramFileLoader(
      fileId: fileId,
      service: service,
      builder: (path) {
        if (path != null) {
          return Image.file(
            File(path),
            width: width,
            height: height,
            fit: BoxFit.cover,
          );
        }
        return Container(
          width: width,
          height: height,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Icon(Icons.movie_outlined),
        );
      },
    );
  }
}

/// 简易日期：2026年11月28日。
String telegramDateText(DateTime date) =>
    '${date.year}年${date.month}月${date.day}日';

/// 简易时长：12:34 / 1:02:03。
String telegramDurationText(int seconds) {
  final total = seconds < 0 ? 0 : seconds;
  String two(int v) => v.toString().padLeft(2, '0');
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final rest = total % 60;
  if (hours > 0) return '$hours:${two(minutes)}:${two(rest)}';
  return '$minutes:${two(rest)}';
}

/// 文件大小：812 MB / 23.4 MB / 512 KB。
String telegramSizeText(int bytes) {
  if (bytes <= 0) return '';
  const mb = 1024 * 1024;
  const kb = 1024;
  if (bytes >= mb) {
    final value = bytes / mb;
    return value >= 100
        ? '${value.round()} MB'
        : '${value.toStringAsFixed(1)} MB';
  }
  if (bytes >= kb) return '${(bytes / kb).round()} KB';
  return '$bytes B';
}
