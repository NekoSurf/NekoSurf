import 'dart:io';

/// Finds the copy on the phone of the 4chan image or video at a URL, kept by
/// a feature above media (threads saved for offline), which sets it. Media
/// looks there before any cache or download, without knowing that feature.
File? Function(String url) localMediaLookup = (String url) => null;

/// Waits, a little at most, till [localMediaLookup] knows what's on the
/// phone, as at launch, when it's being read.
Future<void> Function() localMediaLoaded = () async {};

/// The copy of [url] on the phone, if there is one ([localMediaLookup]).
File? localMediaFile(String url) => localMediaLookup(url);
