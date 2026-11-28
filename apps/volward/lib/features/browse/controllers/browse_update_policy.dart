enum SessionUiFlush { none, homeSummary, browseResults, page }

SessionUiFlush sessionUiFlushFor({
  required bool snapshotIdChanged,
  required bool catalogChanged,
  required bool targetPreviewChanged,
  required bool deletingChanged,
  required bool refreshingChanged,
  required bool postDeleteRefreshChanged,
  required bool scanStarted,
  required bool scanStopped,
  bool browseResultsLayoutChanged = false,
}) {
  if (scanStarted ||
      scanStopped ||
      targetPreviewChanged ||
      deletingChanged ||
      refreshingChanged ||
      postDeleteRefreshChanged) {
    return SessionUiFlush.page;
  }
  if (snapshotIdChanged || catalogChanged) {
    if (browseResultsLayoutChanged) {
      return SessionUiFlush.page;
    }
    return SessionUiFlush.browseResults;
  }
  return SessionUiFlush.none;
}

/// Tracks authoritative data revisions without owning snapshot/catalog data.
class BrowseDataRevision {
  String? snapshotId;
  int catalogVersion = -1;

  ({bool snapshotChanged, bool catalogChanged, bool dataChanged}) observe({
    required String? snapshotId,
    required int catalogVersion,
    required bool targetPreviewChanged,
  }) {
    final snapshotChanged = snapshotId != null && snapshotId != this.snapshotId;
    final catalogChanged = catalogVersion != this.catalogVersion;
    final dataChanged =
        snapshotChanged || catalogChanged || targetPreviewChanged;
    if (dataChanged) {
      if (snapshotChanged) this.snapshotId = snapshotId;
      this.catalogVersion = catalogVersion;
    }
    return (
      snapshotChanged: snapshotChanged,
      catalogChanged: catalogChanged,
      dataChanged: dataChanged,
    );
  }
}
