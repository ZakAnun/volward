import 'package:flutter_test/flutter_test.dart';
import 'package:volward/ai/ai_coverage_job_controller.dart' as old_job;
import 'package:volward/ai/ai_analysis_gateway.dart' as old_gateway;
import 'package:volward/ai/coverage_job_state.dart' as old_state;
import 'package:volward/features/ai_coverage/application/ai_coverage_job_controller.dart'
    as job;
import 'package:volward/features/ai_coverage/ports/ai_analysis_gateway.dart'
    as gateway;
import 'package:volward/features/ai_coverage/domain/coverage_job_state.dart'
    as state;

void main() {
  test('canonical entry points retain legacy runtime types', () {
    expect(
      identical(job.CoverageJobController, old_job.CoverageJobController),
      isTrue,
    );
    expect(
      identical(gateway.AiAnalysisGateway, old_gateway.AiAnalysisGateway),
      isTrue,
    );
    expect(
      identical(state.CoverageJobState, old_state.CoverageJobState),
      isTrue,
    );
    expect(state.CoverageJobStatus.values, old_state.CoverageJobStatus.values);
  });
}
