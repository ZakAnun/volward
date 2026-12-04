// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'asset_resolver.dart';
import 'checksum.dart';
import 'downloader.dart';
import 'platform_installer.dart';
import 'update_models.dart';
import 'url_opener.dart';
import 'version_compare.dart';
import 'version_source.dart';

class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required LocalVersionReader localVersionReader,
    required VersionSource versionSource,
    required Downloader downloader,
    required PlatformInstaller installer,
    required UrlOpener urlOpener,
    required this.os,
    required this.abi,
    required Directory Function() tempDirectoryBuilder,
  }) : _localVersionReader = localVersionReader,
       _versionSource = versionSource,
       _downloader = downloader,
       _installer = installer,
       _urlOpener = urlOpener,
       _tempDirectoryBuilder = tempDirectoryBuilder;

  factory AppUpdater.test({String localVersion = '0.0.0'}) {
    return AppUpdater(
      localVersionReader: _TestLocalVersionReader(localVersion),
      versionSource: _TestVersionSource(localVersion),
      downloader: const _TestDownloader(),
      installer: const UnsupportedInstaller(),
      urlOpener: const _TestUrlOpener(),
      os: 'test',
      abi: Abi.current(),
      tempDirectoryBuilder: () => Directory.systemTemp,
    );
  }

  final LocalVersionReader _localVersionReader;
  final VersionSource _versionSource;
  final Downloader _downloader;
  final PlatformInstaller _installer;
  final UrlOpener _urlOpener;
  final String os;
  final Abi abi;
  final Directory Function() _tempDirectoryBuilder;

  UpdateStatus _status = UpdateStatus.idle;
  UpdateStatus get status => _status;

  bool _dismissedThisSession = false;

  /// Guards against concurrent operations. Each top-level method sets this on
  /// entry and clears it in a finally block. A second call that arrives while
  /// an operation is already in flight returns early rather than racing —
  /// except a user-initiated [check], which waits for the in-flight op then
  /// runs a fresh check.
  bool _inFlight = false;

  /// Completes when the current in-flight operation finishes. Used by
  /// user-initiated [check] to wait out a background prefetch before rechecking.
  Completer<void>? _inFlightDone;

  /// True while a downloaded package is waiting and the user has not dismissed
  /// the home-page pill this session.
  bool get showsReadyBanner =>
      !_dismissedThisSession && _status.phase == UpdatePhase.readyToInstall;

  /// Version string for the package waiting at [UpdatePhase.readyToInstall].
  String? get readyInstallVersion => _status.phase == UpdatePhase.readyToInstall
      ? _status.release?.version
      : null;

  /// Hides the home-page pill for this session. Deliberately leaves [_status]
  /// alone: the downloaded package stays installable from the settings page.
  void dismissReadyToInstall() {
    _dismissedThisSession = true;
    notifyListeners();
  }

  String? _cachedLocalVersion;
  Future<String> localVersion() async {
    return _cachedLocalVersion ??= await _localVersionReader.currentVersion();
  }

  Future<void> check({required bool userInitiated}) async {
    // Background checks no-op while busy. A Settings "Check for updates" waits
    // for the in-flight op (e.g. prefetch), then performs a fresh check so the
    // user always gets a current answer.
    while (_inFlight) {
      if (!userInitiated) return;
      await _inFlightDone?.future;
    }
    _inFlight = true;
    final done = Completer<void>();
    _inFlightDone = done;
    final previousStatus = _status;
    try {
      _setStatus(const UpdateStatus(phase: UpdatePhase.checking));
      final local = await localVersion();
      final release = await _versionSource.fetchLatest();
      if (!_shouldFetchRelease(
        release,
        localVersion: local,
        priorStatus: previousStatus,
      )) {
        if (previousStatus.phase == UpdatePhase.readyToInstall &&
            previousStatus.release != null) {
          // Remote does not beat the parked package — keep it installable.
          _setStatus(previousStatus);
          return;
        }
        _setStatus(UpdateStatus(phase: UpdatePhase.upToDate, release: release));
        return;
      }

      final candidates = resolveAssetCandidates(
        assets: release.assets,
        os: os,
        abi: abi,
        version: release.version,
      );
      if (candidates.isEmpty) {
        _setStatus(
          UpdateStatus(
            phase: UpdatePhase.error,
            release: release,
            failureKind: UpdateFailureKind.noMatchingAsset,
            errorMessage: 'No matching asset for $os/$abi',
          ),
        );
        return;
      }
      ReleaseAsset inheritChecksum(ReleaseAsset asset) {
        return withInheritedChecksum(
          asset,
          release.assets,
          os: os,
          abi: abi,
          version: release.version,
        );
      }

      // Prefer runtime capability over integrity so non-AppImage / non-bundle
      // installs get unsupportedRuntime instead of a misleading checksum error.
      if (!_installer.canAutoInstall) {
        _setStatus(
          UpdateStatus(
            phase: UpdatePhase.error,
            release: release,
            matchedAsset: inheritChecksum(candidates.first),
            failureKind: UpdateFailureKind.unsupportedRuntime,
            errorMessage: 'Auto-update unsupported for this install',
          ),
        );
        return;
      }
      ReleaseAsset? verifiedAsset;
      UpdateFailureKind? candidateFailure;
      String? candidateError;
      for (final raw in candidates) {
        final asset = inheritChecksum(raw);
        // Convention asset URLs always include a `.sha256` sidecar path, but
        // older releases may not have uploaded that file. Probe before
        // advertising an installable update.
        final expectedSha256 = await _downloader.resolveExpectedSha256(asset);
        if (expectedSha256 == null) {
          candidateFailure = UpdateFailureKind.integrity;
          candidateError = 'Missing SHA-256 checksum for ${asset.name}';
          continue;
        }
        // Page/Atom paths synthesize download URLs; confirm the binary exists.
        final reachable = await _downloader.isDownloadReachable(asset);
        if (!reachable) {
          candidateFailure = UpdateFailureKind.noMatchingAsset;
          candidateError = 'Asset not reachable: ${asset.name}';
          continue;
        }
        verifiedAsset = asset.copyWith(sha256: expectedSha256);
        break;
      }
      if (verifiedAsset == null) {
        _setStatus(
          UpdateStatus(
            phase: UpdatePhase.error,
            release: release,
            matchedAsset: inheritChecksum(candidates.first),
            failureKind: candidateFailure ?? UpdateFailureKind.noMatchingAsset,
            errorMessage: candidateError ?? 'No matching asset for $os/$abi',
          ),
        );
        return;
      }

      final supersededDownload =
          previousStatus.phase == UpdatePhase.readyToInstall
          ? previousStatus.downloadedFile
          : null;

      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.available,
          release: release,
          matchedAsset: verifiedAsset,
        ),
      );
      if (supersededDownload != null) {
        await _deleteDownloadArtifact(supersededDownload);
      }
    } catch (error, stackTrace) {
      if (!userInitiated) {
        if (previousStatus.phase == UpdatePhase.readyToInstall) {
          _setStatus(previousStatus);
        } else {
          _setStatus(UpdateStatus.idle);
        }
        return;
      }
      debugPrint('AppUpdater.check failed: $error\n$stackTrace');
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.error,
          failureKind: UpdateFailureKind.network,
          errorMessage: error.toString(),
        ),
      );
    } finally {
      _inFlight = false;
      if (!done.isCompleted) done.complete();
      if (identical(_inFlightDone, done)) _inFlightDone = null;
    }
  }

  /// Fetches and verifies the package, then parks at
  /// [UpdatePhase.readyToInstall]. Never installs.
  Future<void> downloadOnly() async {
    // A concurrent call — e.g. the user clicking "Update now" while a
    // background prefetch is already downloading — would race to write the
    // status and potentially create two temp directories. Guard against it.
    if (_inFlight) return;
    if (_status.phase != UpdatePhase.available) {
      throw StateError(
        'Cannot download update while phase is ${_status.phase.name}',
      );
    }
    final release = _status.release;
    final asset = _status.matchedAsset;
    if (release == null || asset == null) {
      throw StateError('No available update to download');
    }

    _inFlight = true;
    final done = Completer<void>();
    _inFlightDone = done;
    final tempDirectory = _tempDirectoryBuilder();
    try {
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.downloading,
          release: release,
          matchedAsset: asset,
          progress: 0,
        ),
      );
      final file = await _downloader.download(
        asset,
        directory: tempDirectory,
        onProgress: (progress) {
          _setStatus(
            UpdateStatus(
              phase: UpdatePhase.downloading,
              release: release,
              matchedAsset: asset,
              progress: progress,
            ),
          );
        },
      );
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.readyToInstall,
          release: release,
          matchedAsset: asset,
          progress: 1,
          downloadedFile: file,
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('AppUpdater.downloadOnly failed: $error\n$stackTrace');
      // Best-effort cleanup: a failed download leaves an empty or partial file
      // and the temp directory behind. Remove it so successive retries don't
      // accumulate orphaned `volward_update_*` dirs.
      try {
        await tempDirectory.delete(recursive: true);
      } catch (_) {}
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.error,
          release: release,
          matchedAsset: asset,
          failureKind: _failureKindForInstallError(error),
          errorMessage: error.toString(),
        ),
      );
    } finally {
      _inFlight = false;
      if (!done.isCompleted) done.complete();
      if (identical(_inFlightDone, done)) _inFlightDone = null;
    }
  }

  /// Replaces the app with the already-downloaded package and relaunches.
  ///
  /// On the happy path this does not return — the platform installer exits the
  /// process.
  Future<void> installDownloaded() async {
    if (_inFlight) return;
    // Precondition checks throw synchronously before touching any state —
    // same contract as downloadOnly() — so callers get a clear programmer error
    // rather than an opaque error-phase transition.
    if (_status.phase != UpdatePhase.readyToInstall) {
      throw StateError(
        'Cannot install update while phase is ${_status.phase.name}',
      );
    }
    final release = _status.release;
    final asset = _status.matchedAsset;
    final file = _status.downloadedFile;
    if (release == null || file == null) {
      throw StateError('No downloaded update to install');
    }
    _inFlight = true;
    final done = Completer<void>();
    _inFlightDone = done;
    try {
      // Re-verify the downloaded file before handing it to the installer.
      // The downloader already checked the hash, but the window between
      // download and install is nonzero and the file sits in a temp directory
      // that is world-readable on most platforms.
      if (asset != null) {
        final expected = asset.sha256;
        if (expected != null && expected.isNotEmpty) {
          final actual = await sha256File(file);
          if (actual != expected) {
            throw UpdateIntegrityException(
              'SHA-256 mismatch before install for ${asset.name}: '
              'expected $expected, got $actual',
            );
          }
        }
      }
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.installing,
          release: release,
          matchedAsset: asset,
          progress: 1,
          downloadedFile: file,
        ),
      );
      await _installer.installAndRelaunch(downloaded: file, release: release);
    } catch (error, stackTrace) {
      debugPrint('AppUpdater.installDownloaded failed: $error\n$stackTrace');
      _setStatus(
        UpdateStatus(
          phase: UpdatePhase.error,
          release: release,
          matchedAsset: asset,
          failureKind: _failureKindForInstallError(error),
          errorMessage: error.toString(),
        ),
      );
    } finally {
      _inFlight = false;
      if (!done.isCompleted) done.complete();
      if (identical(_inFlightDone, done)) _inFlightDone = null;
    }
  }

  /// One-shot download + install, used by the settings page's "Update now".
  Future<void> downloadAndInstall() async {
    await downloadOnly();
    if (_status.phase != UpdatePhase.readyToInstall) return;
    await installDownloaded();
  }

  /// Startup path: check silently, and if a newer release exists, fetch it in
  /// the background so the home page can offer a one-tap install. Never throws
  /// and never installs.
  ///
  /// When a package is already parked at [UpdatePhase.readyToInstall] and a
  /// newer release appears, the stale download is discarded and replaced.
  Future<void> checkAndPrefetch() async {
    await check(userInitiated: false);
    if (_status.phase != UpdatePhase.available) return;
    await downloadOnly();
  }

  UpdateFailureKind _failureKindForInstallError(Object error) {
    if (error is UnsupportedError) return UpdateFailureKind.unsupportedRuntime;
    if (error is UpdateIntegrityException) return UpdateFailureKind.integrity;
    if (_status.phase == UpdatePhase.downloading) {
      return UpdateFailureKind.download;
    }
    return UpdateFailureKind.install;
  }

  Future<void> openDownloadPage() async {
    final url = _status.release?.htmlUrl;
    await _urlOpener.open(
      url == null || url.isEmpty
          ? 'https://github.com/ZakAnun/volward/releases/latest'
          : url,
    );
  }

  void _setStatus(UpdateStatus next) {
    _status = next;
    notifyListeners();
  }

  bool _shouldFetchRelease(
    ReleaseInfo release, {
    required String localVersion,
    required UpdateStatus priorStatus,
  }) {
    final beatsLocal = isRemoteNewer(
      remoteTag: release.tagName,
      localVersion: localVersion,
    );
    final beatsParked = _remoteBeatsParked(release, priorStatus: priorStatus);
    if (beatsParked) return true;
    if (!beatsLocal) return false;
    return !_alreadyParked(release, priorStatus: priorStatus);
  }

  bool _remoteBeatsParked(
    ReleaseInfo release, {
    required UpdateStatus priorStatus,
  }) {
    if (priorStatus.phase != UpdatePhase.readyToInstall) return false;
    final parked = priorStatus.release?.version;
    if (parked == null) return false;
    return compareSemver(release.version, parked) > 0;
  }

  bool _alreadyParked(
    ReleaseInfo release, {
    required UpdateStatus priorStatus,
  }) {
    if (priorStatus.phase != UpdatePhase.readyToInstall) return false;
    final parked = priorStatus.release?.version;
    if (parked == null) return false;
    return compareSemver(release.version, parked) <= 0;
  }

  Future<void> _deleteDownloadArtifact(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
      final parent = file.parent;
      if (await parent.exists()) {
        await parent.delete(recursive: true);
      }
    } catch (error, stackTrace) {
      debugPrint(
        'AppUpdater._deleteDownloadArtifact failed: $error\n$stackTrace',
      );
    }
  }
}

class _TestLocalVersionReader implements LocalVersionReader {
  const _TestLocalVersionReader(this.version);

  final String version;

  @override
  Future<String> currentVersion() async => version;
}

class _TestVersionSource implements VersionSource {
  const _TestVersionSource(this.version);

  final String version;

  @override
  Future<ReleaseInfo> fetchLatest() async => ReleaseInfo(
    tagName: 'v$version',
    version: version,
    htmlUrl: 'https://example.invalid/releases/latest',
    body: '',
    assets: const [],
  );
}

class _TestDownloader implements Downloader {
  const _TestDownloader();

  @override
  Future<String?> resolveExpectedSha256(ReleaseAsset asset) async => null;

  @override
  Future<bool> isDownloadReachable(ReleaseAsset asset) async => false;

  @override
  Future<File> download(
    ReleaseAsset asset, {
    required Directory directory,
    DownloadProgress? onProgress,
  }) {
    throw UnsupportedError('Downloads are disabled in AppUpdater.test');
  }
}

class _TestUrlOpener implements UrlOpener {
  const _TestUrlOpener();

  @override
  Future<bool> open(String url) async => true;
}
