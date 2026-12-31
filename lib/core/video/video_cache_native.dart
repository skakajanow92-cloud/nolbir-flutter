import 'package:flutter_video_caching/flutter_video_caching.dart';

Future<void> initVideoCache() async {
  VideoProxy.init();
}

// Şu an kullandığın çağrı farklıysa onu buraya taşı
String cachedVideoUrl(String url) => url.toLocalUrl();