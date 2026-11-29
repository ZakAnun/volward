#!/usr/bin/env python3
"""Behavior fixtures for normalized graphs and migration policies."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from dart_dependency_graph import DartGraph
from check_dart_graph import architecture, legacy_errors, load_cycles


class GraphTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.lib = self.root / 'apps/volward/lib'
        self.lib.mkdir(parents=True)

    def file(self, name, content='const value = true;'):
        path = self.lib / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)

    def test_conditional_export_and_package_paths_are_normalized(self):
        self.file('a.dart', "export 'base.dart' if (dart.library.io) 'package:volward/sub/../native.dart';")
        self.file('base.dart')
        self.file('native.dart', "import 'a.dart';")
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertEqual(graph.exports['a.dart'], {'base.dart', 'native.dart'})
        self.assertEqual(graph.cycles(), [['a.dart', 'native.dart']])

    def test_comments_literals_and_nested_comments_are_not_directives(self):
        self.file('a.dart', '''/* outer /* import 'bad.dart'; */ export 'bad2.dart'; */
const text = "import 'bad3.dart';";
const raw = r"export 'bad4.dart';";
const triple = """part 'bad5.dart';""";
// import 'bad6.dart';
import
  'base.dart';
''')
        self.file('base.dart')
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertEqual(graph.edges['a.dart'], {'base.dart'})

    def test_invalid_import_in_part_is_rejected(self):
        self.file('owner.dart', "part 'part.dart';")
        self.file('part.dart', "part of 'owner.dart'; import 'child.dart';")
        self.file('child.dart', "import 'owner.dart';")
        self.assertTrue(any('part must not declare' in e for e in DartGraph(self.root).errors))

    def test_direct_self_import_is_still_a_cycle(self):
        self.file('self.dart', "import 'self.dart';")
        self.assertEqual(DartGraph(self.root).cycles(), [['self.dart']])

    def test_extra_edge_detected_even_when_scc_members_unchanged(self):
        self.file('a.dart', "import 'b.dart';")
        self.file('b.dart', "import 'c.dart';")
        self.file('c.dart', "import 'a.dart';")
        before = DartGraph(self.root)
        self.file('a.dart', "import 'b.dart'; import 'c.dart';")
        after = DartGraph(self.root)
        self.assertEqual(before.cycles(), after.cycles())
        self.assertEqual(set(after.cycle_edges()) - set(before.cycle_edges()), {'a.dart -> c.dart'})

    def test_missing_conditional_export_and_escape_are_errors(self):
        self.file('a.dart', "export 'b.dart' if (dart.library.io) 'missing.dart'; import '../../../outside.dart';")
        self.file('b.dart')
        graph = DartGraph(self.root)
        self.assertTrue(any('missing.dart' in x for x in graph.errors))
        self.assertTrue(any('escapes lib' in x for x in graph.errors))

    def test_ui_barrel_cannot_expose_native_implementation(self):
        self.file('features/page.dart', "import '../barrel.dart';")
        self.file('barrel.dart', "export 'second.dart';")
        self.file('second.dart', "export 'infrastructure/bridge/native.dart';")
        self.file('infrastructure/bridge/native.dart')
        errors = architecture(DartGraph(self.root))
        self.assertTrue(any('features/page.dart' in e and 'exposes' in e for e in errors))

    def test_ordinary_dependency_injection_is_not_a_barrel_leak(self):
        self.file('features/page.dart', "import '../port.dart';")
        self.file('port.dart', "import 'implementation.dart';")
        self.file('implementation.dart', "import 'infrastructure/bridge/native.dart';")
        self.file('infrastructure/bridge/native.dart')
        self.assertEqual(architecture(DartGraph(self.root)), [])

    def test_singleton_tokens_ignore_comments_and_strings_but_handle_spaces(self):
        self.file('features/page.dart', '''// VolwardSession.instance
const text = 'VolwardNativeBridge.instance';''')
        self.assertEqual(architecture(DartGraph(self.root)), [])
        self.file('features/page.dart', 'final x = VolwardSession /* old */ . instance;')
        self.assertTrue(architecture(DartGraph(self.root)))

    def test_legacy_freeze_rejects_new_implementation_and_caller(self):
        self.file('ai/old.dart')
        self.file('ai/new.dart')
        self.file('features/page.dart', "import '../ai/old.dart';")
        policy = self.root / 'policy.json'
        policy.write_text(json.dumps({'entries': ['ai/old.dart'], 'implementations': ['ai/old.dart'], 'callers': []}))
        errors = legacy_errors(DartGraph(self.root), policy)
        self.assertTrue(any('ai/new.dart' in e for e in errors))
        self.assertTrue(any('features/page.dart -> ai/old.dart' in e for e in errors))

    def test_compatibility_forwarding_is_allowed_but_cannot_regrow_logic(self):
        self.file('ai/old.dart', "export '../domain.dart';")
        self.file('domain.dart')
        policy = self.root / 'policy.json'
        policy.write_text(json.dumps({'entries': ['ai/old.dart'], 'implementations': [], 'callers': []}))
        self.assertEqual(legacy_errors(DartGraph(self.root), policy), [])
        self.file('ai/old.dart', "export '../domain.dart'; const newLogic = true;")
        self.assertTrue(legacy_errors(DartGraph(self.root), policy))

    def test_new_legacy_forwarder_is_not_a_new_entry_loophole(self):
        self.file('ai/new.dart', "export '../domain.dart';")
        self.file('domain.dart')
        policy = self.root / 'policy.json'
        policy.write_text(json.dumps({'entries': [], 'implementations': [], 'callers': []}))
        self.assertTrue(any('new legacy AI entry' in e for e in legacy_errors(DartGraph(self.root), policy)))

    def test_conditional_comparison_literal_is_not_a_uri(self):
        self.file('a.dart', "import 'base.dart' if (dart.library.io == 'true') 'native.dart';")
        self.file('base.dart')
        self.file('native.dart')
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertEqual(graph.edges['a.dart'], {'base.dart', 'native.dart'})

    def test_part_requires_reciprocal_owner_declaration(self):
        self.file('a.dart', "part of 'b.dart';")
        self.file('b.dart')
        self.assertTrue(any('reciprocal' in e for e in DartGraph(self.root).errors))

    def test_named_part_ownership_is_validated(self):
        self.file('owner.dart', "library my.library; part 'child.dart';")
        self.file('child.dart', 'part of my.library;')
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertEqual(len(graph.collapsed()), 1)
        self.assertEqual(graph.cycles(), [])

    def test_named_feature_part_cannot_belong_to_session(self):
        self.file('volward_session.dart', "library session; part 'features/page.dart';")
        self.file('features/page.dart', 'part of session;')
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertTrue(any('feature file must not be a part' in e for e in architecture(graph)))

    def test_ai_domain_cannot_import_legacy_infrastructure_or_widgets(self):
        self.file('features/ai_coverage/domain/state.dart', "import '../../../ai/service.dart';")
        self.file('ai/service.dart')
        self.assertTrue(any('AI domain' in e for e in architecture(DartGraph(self.root))))

    def test_nested_interpolation_does_not_create_directive(self):
        self.file('a.dart', 'const s = "${"import \'missing.dart\';"}";')
        self.assertEqual(DartGraph(self.root).errors, [])

    def test_escaped_uri_resolves_decoded_target(self):
        self.file('a.dart', r"import '\u0062.dart';")
        self.file('b.dart')
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertEqual(graph.edges['a.dart'], {'b.dart'})

    def test_domain_rejects_sdk_filesystem_dependencies(self):
        self.file('features/ai_coverage/domain/model.dart', "import 'dart:io';")
        self.assertTrue(any('AI domain' in e for e in architecture(DartGraph(self.root))))

    def test_missing_edge_baseline_fails_closed_in_normal_mode(self):
        self.file('a.dart')
        baseline = self.root / 'accepted-dart-cycles.json'
        baseline.write_text('[]')
        result = subprocess.run([sys.executable, str(Path(__file__).with_name('check_dart_graph.py')), '--root', str(self.root), '--accepted-cycles', str(baseline), '--check'], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn('accepted-dart-cycle-edges.json', result.stderr)

    def test_domain_cannot_reach_sdk_io_through_export_barrel(self):
        self.file('features/ai_coverage/domain/model.dart', "import 'package:volward/io_types.dart'; typedef Source = File;")
        self.file('io_types.dart', "export 'dart:io' show File;")
        graph = DartGraph(self.root)
        self.assertEqual(graph.errors, [])
        self.assertTrue(any('AI domain' in e for e in architecture(graph)))

    def test_ordinary_import_does_not_expose_transitive_sdk_api(self):
        self.file('features/ai_coverage/domain/model.dart', "import 'package:volward/contract.dart';")
        self.file('contract.dart', "import 'implementation.dart';")
        self.file('implementation.dart', "import 'dart:io';")
        self.assertEqual(architecture(DartGraph(self.root)), [])

    def test_malformed_cycle_baseline_is_rejected(self):
        path = self.root / 'cycles.json'
        for value in [None, [1], [[]], [['a', 'a']], [['a'], ['a']]]:
            path.write_text(json.dumps(value))
            with self.assertRaises(ValueError):
                load_cycles(path)


if __name__ == '__main__':
    unittest.main()
