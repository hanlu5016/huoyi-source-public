-keep class okhttp3.** { *; }
-keep class okio.** { *; }
-keep class org.jsoup.** { *; }
-keep class com.google.gson.** { *; }
-keep class com.xunlei.** { *; }
-keep class com.github.catvod.Init { *; }
-keep class com.github.catvod.utils.Prefers { *; }
-keep class com.github.catvod.utils.Path { *; }
# HTML 取页：Chaquopy 按名调 runner、jar 按父优先链基类与助手，名与成员都不能混淆。
-keep class moyi.HtmlPageRunner { *; }
-keep class com.github.catvod.crawler.Spider { *; }
-keep class com.github.catvod.crawler.Html* { *; }
-keep class com.github.catvod.spider.Init { *; }
-keepattributes Signature
# VLC/IJK 核（2026-11-30）：两边都靠 JNI 按名回调 Java 层
# （事件分发、监听器、轨道信息），AAR 不带 consumer 规则，
# 类名与成员一律保住，防 release 混淆后原生侧找不到方法。
-keep class org.videolan.libvlc.** { *; }
-keep class tv.danmaku.ijk.media.player.** { *; }
