#!/usr/bin/env python3
"""CLI policy checks on the shared Dart dependency graph."""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from dart_dependency_graph import DartGraph, tokens


def load_strings(path):
    data = json.loads(path.read_text())
    if not isinstance(data, list) or any(not isinstance(x, str) for x in data) or len(data) != len(set(data)):
        raise ValueError(f'expected unique string array: {path}')
    return sorted(data)


def load_cycles(path):
    data = json.loads(path.read_text())
    if not isinstance(data, list) or any(not isinstance(c, list) or not c or any(not isinstance(x, str) for x in c) or len(c) != len(set(c)) for c in data):
        raise ValueError(f'expected nonempty cycle arrays: {path}')
    normalized = sorted(sorted(c) for c in data)
    if len(normalized) != len({tuple(c) for c in normalized}):
        raise ValueError(f'duplicate cycles: {path}')
    return normalized


def cycle_diff(actual, accepted):
    for c in actual:
        if c not in accepted:
            overlap = [old for old in accepted if set(c) & set(old)]
            label = 'expanded' if any(set(old) < set(c) for old in overlap) else 'reduced' if any(set(c) < set(old) for old in overlap) else 'added'
            group = 'generated localization' if all(n.startswith('l10n/generated/') for n in c) else 'handwritten'
            print(f'SCC {label} ({group}): {json.dumps(c)}', file=sys.stderr)
    for c in accepted:
        if c not in actual:
            print(f'SCC removed/replaced: {json.dumps(c)}', file=sys.stderr)


def forbidden_domain_uri(uri):
    return uri in {'dart:io', 'dart:ffi', 'dart:isolate', 'dart:ui', 'dart:ui_web'} or uri.startswith('package:flutter/')


def architecture(graph):
    errors = []
    root_ui = {'home_page.dart', 'directory_details_page.dart', 'settings_page.dart', 'storage_overview.dart'}
    for source, directives in graph.directives.items():
        if source.startswith('features/ai_coverage/domain/'):
            for kind, uri in graph.uris[source]:
                if forbidden_domain_uri(uri):
                    errors.append(f'{source}: AI domain must not access {uri}')
        ui = source.startswith(('features/', 'widgets/', 'shared/')) or source in root_ui
        for kind, target in directives:
            if kind == 'part of' and source.startswith('features/') and target == 'volward_session.dart':
                errors.append(f'{source}: feature file must not be a part of volward_session.dart')
            if kind not in ('import', 'export'):
                continue
            for exposed in graph.exposed(target):
                if source.startswith('features/ai_coverage/domain/'):
                    for exported_kind, uri in graph.uris.get(exposed, []):
                        if exported_kind == 'export' and forbidden_domain_uri(uri):
                            errors.append(f'{source} -> {target} exposes {uri}: AI domain must not access SDK/UI implementations')
                if ui and (exposed == 'bridge/native_bridge.dart' or exposed.startswith(('bridge/bindings/', 'infrastructure/bridge/'))):
                    errors.append(f'{source} -> {target} exposes {exposed}: UI must not access native implementations')
                if source.startswith('shared/') and (exposed.startswith(('features/', 'ai/')) or exposed in {'volward_session.dart', 'snapshot_catalog.dart', 'directory_details_page.dart', 'main.dart'}):
                    errors.append(f'{source} -> {target}: shared code must not access application implementations')
                if source.startswith('features/ai_coverage/domain/') and (exposed.startswith(('ai/', 'infrastructure/', 'widgets/', 'bridge/')) or exposed == 'volward_session.dart'):
                    errors.append(f'{source} -> {target}: AI domain must not access legacy, UI or infrastructure implementations')
                if source.startswith('core/') and exposed.startswith('infrastructure/'):
                    errors.append(f'{source} -> {target}: core must not access infrastructure implementations')
        if source.startswith(('features/', 'widgets/', 'shared/')):
            # Tokens avoid commented examples and strings; whitespace cannot bypass this rule.
            stream = list(tokens(graph.sources[source]))
            for i in range(len(stream) - 2):
                if stream[i] in [('word', 'VolwardNativeBridge'), ('word', 'VolwardSession')] and stream[i + 1:i + 3] == [('symbol', '.'), ('word', 'instance')]:
                    errors.append(f'{source}: UI must not read infrastructure singletons')
    return sorted(set(errors))


def legacy_errors(graph, path):
    policy = json.loads(path.read_text())
    if not isinstance(policy, dict) or set(policy) != {'entries', 'implementations', 'callers'}:
        raise ValueError('invalid legacy policy keys')
    entries, implementations, callers = policy['entries'], policy['implementations'], policy['callers']
    if not isinstance(entries, list) or any(not isinstance(x, str) or not x.startswith('ai/') for x in entries):
        raise ValueError('invalid legacy entry inventory')
    if not isinstance(implementations, list) or any(not isinstance(x, str) or not x.startswith('ai/') for x in implementations):
        raise ValueError('invalid legacy implementation inventory')
    if not isinstance(callers, list) or any(not isinstance(x, str) or ' -> ai/' not in x for x in callers):
        raise ValueError('invalid legacy caller inventory')
    errors = []
    for name in graph.files:
        if name.startswith('ai/') and name not in entries:
            errors.append(f'new legacy AI entry not allowed: {name}')
        if name.startswith('ai/') and not graph.export_only(name) and name not in implementations:
            errors.append(f'legacy AI implementation not allowed: {name}')
    for source, targets in graph.edges.items():
        if source.startswith('ai/'):
            continue
        for target in targets:
            if target.startswith('ai/') and f'{source} -> {target}' not in callers:
                errors.append(f'new legacy AI caller not allowed: {source} -> {target}')
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', default='.')
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--accepted-cycles', type=Path)
    parser.add_argument('--accepted-cycle-edges', type=Path)
    parser.add_argument('--members-only', action='store_true', help='Explicit fixture/diagnostic mode without internal-edge checking')
    parser.add_argument('--architecture', action='store_true')
    parser.add_argument('--legacy-policy', type=Path)
    args = parser.parse_args()
    try:
        graph = DartGraph(Path(args.root))
        errors = list(graph.errors)
        if args.architecture:
            errors.extend(architecture(graph))
        if args.legacy_policy:
            errors.extend(legacy_errors(graph, args.legacy_policy))
        cycles = graph.cycles()
        if args.check:
            if args.accepted_cycles is None:
                raise ValueError('--check requires --accepted-cycles')
            accepted = load_cycles(args.accepted_cycles)
            if cycles != accepted:
                cycle_diff(cycles, accepted)
                errors.append('SCC mismatch: explicit baseline review required')
            edge_path = args.accepted_cycle_edges
            if args.members_only and edge_path is not None:
                raise ValueError('--members-only cannot be combined with an edge baseline')
            if edge_path is None and not args.members_only:
                candidate = args.accepted_cycles.with_name('accepted-dart-cycle-edges.json')
                edge_path = candidate
            if edge_path:
                accepted_edges = set(load_strings(edge_path))
                actual_edges = set(graph.cycle_edges())
                for edge in sorted(actual_edges - accepted_edges):
                    errors.append(f'cycle edge added: {edge}')
                for edge in sorted(accepted_edges - actual_edges):
                    errors.append(f'cycle edge removed: {edge}; explicit baseline review required')
        for error in errors:
            print(error, file=sys.stderr)
        if errors:
            return 1
        if args.check:
            print(f'dart dependencies: OK ({len(cycles)} cycle(s), {len(graph.collapsed())} libraries)')
        elif args.architecture:
            print('architecture boundaries: OK')
        else:
            print(json.dumps(cycles))
        return 0
    except (OSError, ValueError, TypeError, RecursionError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
