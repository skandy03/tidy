import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/services/ai_candidate_chain.dart';
import 'package:tidy/services/ai_gateway.dart';

/// v1.13.12 第 2 项：只读成员（viewer）在候选链含家庭公用线路时禁止使用家庭 AI。
/// 家庭公用候选的 provider apiKey 为空（转发走 /api/ai/proxy，服务端 403）；
/// 本机自填 Key 直连的候选 apiKey 非空，不受影响。
AiProvider _provider(String id, {String apiKey = ''}) {
  final now = DateTime(2026, 1, 1);
  return AiProvider(
    id: id,
    name: id,
    apiBaseUrl: apiKey.isEmpty ? '' : 'https://api.example.com/v1',
    apiPath: '/chat/completions',
    apiKey: apiKey,
    builtInApiKey: '',
    customHeaders: '{}',
    isBuiltIn: false,
    isEnabled: true,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('AiCandidateChain.viewerBlockedByFamilyRoute', () {
    final family = AiCandidate(
      provider: _provider('family-proxy'),
      modelId: 'm-family',
      type: 'chat',
    );
    final local = AiCandidate(
      provider: _provider('local', apiKey: 'sk-local'),
      modelId: 'm-local',
      type: 'chat',
    );

    test('viewer + 家庭公用线路 → 禁止', () {
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([family], 'viewer'),
        isTrue,
      );
    });

    test('viewer + 仅本机自填 Key → 放行', () {
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([local], 'viewer'),
        isFalse,
      );
    });

    test('viewer + 本机主源 + 家庭备源 → 禁止（链中含家庭线路）', () {
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([local, family], 'viewer'),
        isTrue,
      );
    });

    test('editor / owner / 未知角色 → 放行', () {
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([family], 'editor'),
        isFalse,
      );
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([family], 'owner'),
        isFalse,
      );
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute([family], null),
        isFalse,
      );
    });

    test('空候选链 → 放行（交给上层「未启用线路」提示）', () {
      expect(
        AiCandidateChain.viewerBlockedByFamilyRoute(const [], 'viewer'),
        isFalse,
      );
    });
  });
}
