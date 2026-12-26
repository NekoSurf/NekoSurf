import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/media/local_media.dart';
import 'package:path_provider/path_provider.dart';

// Images are kept on disk as well as in memory, so ones seen before show
// without downloading them again, also after the app restarts.

const String _thumbnailsKey = 'thumbnail_cache';
const String _imagesKey = 'image_cache';

/// Loads thumbnails. Some archives turn away the package's own client (see
/// ArchiveAgentClient).
@visibleForTesting
final FileService thumbnailService = HttpFileService(httpClient: imageClient);

/// 4chan's thumbnails are a few KB each: many, for two weeks.
final CacheManager _thumbnails = CacheManager(
  Config(
    _thumbnailsKey,
    stalePeriod: const Duration(days: 14),
    maxNrOfCacheObjects: 4000,
    fileService: thumbnailService,
  ),
);

/// Full-size images run to a few MB: fewer, and not for as long.
final CacheManager _images = CacheManager(
  Config(
    _imagesKey,
    stalePeriod: const Duration(days: 3),
    maxNrOfCacheObjects: 150,
    // Not asking while 4chan limits full-size files (FileServerLimit).
    fileService: HttpFileService(httpClient: imageClient),
  ),
);

/// A thumbnail (`<tim>s.jpg`): from a thread saved for offline, or the disk
/// cache, when it's there.
ImageProvider<Object> thumbnailImage(String url) =>
    _offline(url) ?? CachedNetworkImageProvider(url, cacheManager: _thumbnails);

ImageProvider<Object> fullImage(String url) =>
    _offline(url) ?? CachedNetworkImageProvider(url, cacheManager: _images);

ImageProvider<Object>? _offline(String url) {
  final File? file = localMediaFile(url);
  return file == null ? null : FileImage(file);
}

/// The cached copy of the image or thumbnail at [url], if there is one. A
/// cache that doesn't answer soon counts as not having it.
Future<File?> cachedImageFile(String url) async {
  try {
    for (final CacheManager cache in [_images, _thumbnails]) {
      final FileInfo? info = await cache
          .getFileFromCache(url)
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (info != null && await info.file.exists()) {
        return info.file;
      }
    }
  } catch (_) {}
  return null;
}

/// What cached images take up on disk, in bytes.
Future<int> imageCacheSize() async {
  try {
    return await imageCacheSizeIn(await getTemporaryDirectory());
  } catch (_) {
    return 0;
  }
}

/// The caches are folders of [temp]. A full one holds thousands of files,
/// too many to look at synchronously on the UI isolate.
@visibleForTesting
Future<int> imageCacheSizeIn(Directory temp) async {
  int total = 0;
  for (final String key in const [_thumbnailsKey, _imagesKey]) {
    final Directory dir = Directory('${temp.path}/$key');
    if (!await dir.exists()) {
      continue;
    }
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is File) {
        total += await entity.length();
      }
    }
  }
  return total;
}

Future<void> clearImageCache() async {
  await _thumbnails.emptyCache();
  await _images.emptyCache();
}

/// The cache manager's default cache, where versions before 453156c kept
/// media. Nothing reads it any more.
const String _oldCacheKey = 'libCachedImageData';

/// Deletes the cache older versions left behind. Meant for launch.
Future<void> deleteOldImageCache() async {
  try {
    await deleteOldImageCacheIn(
      await getTemporaryDirectory(),
      await getApplicationSupportDirectory(),
    );
  } catch (e) {
    debugPrint('deleteOldImageCache error: $e');
  }
}

/// The cached files are in [temp], the database listing them in [support].
@visibleForTesting
Future<void> deleteOldImageCacheIn(Directory temp, Directory support) async {
  final List<FileSystemEntity> old = [
    Directory('${temp.path}/$_oldCacheKey'),
    // SQLite may have left a journal or WAL files beside the database.
    for (final String suffix in const ['', '-journal', '-wal', '-shm'])
      File('${support.path}/$_oldCacheKey.db$suffix'),
  ];
  for (final FileSystemEntity entity in old) {
    if (await entity.exists()) {
      await entity.delete(recursive: true);
    }
  }
}
