class CoverageVerdict {
  const CoverageVerdict({
    required this.path,
    required this.verdict,
    required this.confidence,
    required this.reason,
    required this.coverageSource,
    required this.sizeBytes,
    this.groupMemberCount,
  });

  factory CoverageVerdict.fromJson(Map<String, dynamic> json) =>
      CoverageVerdict(
        path: json['path'] as String,
        verdict: json['verdict'] as String,
        confidence: json['confidence'] as String,
        reason: json['reason'] as String,
        coverageSource: json['coverage_source'] as String,
        sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
        groupMemberCount: (json['group_member_count'] as num?)?.toInt(),
      );

  final String path;
  final String verdict;
  final String confidence;
  final String reason;
  final String coverageSource;
  final int sizeBytes;
  final int? groupMemberCount;

  Map<String, dynamic> toJson() => {
    'path': path,
    'verdict': verdict,
    'confidence': confidence,
    'reason': reason,
    'coverage_source': coverageSource,
    'size_bytes': sizeBytes,
    if (groupMemberCount != null) 'group_member_count': groupMemberCount,
  };
}
