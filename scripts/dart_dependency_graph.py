"""Dependency-only Dart lexer/graph. No Dart SDK or third-party packages required.

This reads directives, not executable Dart semantics. Conditional URI branches are
all dependencies. Export closure models names a barrel exposes, not arbitrary
transitive imports (which would incorrectly forbid dependency injection).
"""
from __future__ import annotations

from pathlib import Path


def tokens(source: str):
    i = 0
    while i < len(source):
        if source[i].isspace():
            i += 1
        elif source.startswith('//', i):
            end = source.find('\n', i)
            i = len(source) if end < 0 else end
        elif source.startswith('/*', i):
            depth = 1
            i += 2
            while i < len(source) and depth:
                if source.startswith('/*', i):
                    depth += 1
                    i += 2
                elif source.startswith('*/', i):
                    depth -= 1
                    i += 2
                else:
                    i += 1
        elif source[i] in "\"'" or (source[i] == 'r' and i + 1 < len(source) and source[i + 1] in "\"'"):
            raw = source[i] == 'r'
            i += int(raw)
            quote = source[i]
            delimiter = quote * (3 if source.startswith(quote * 3, i) else 1)
            i += len(delimiter)
            value = []
            while i < len(source) and not source.startswith(delimiter, i):
                if source[i] == '\\' and not raw and i + 1 < len(source):
                    i += 1
                value.append(source[i])
                i += 1
            i += len(delimiter)
            yield ('string', ''.join(value))
        elif source[i].isalpha() or source[i] in '_$':
            end = i + 1
            while end < len(source) and (source[end].isalnum() or source[end] in '_$'):
                end += 1
            yield ('word', source[i:end])
            i = end
        else:
            yield ('symbol', source[i])
            i += 1


class DartGraph:
    def __init__(self, root: Path):
        self.lib = (root / 'apps/volward/lib').resolve()
        if not self.lib.is_dir():
            raise ValueError(f'Dart lib directory not found: {self.lib}')
        self.files = {p.relative_to(self.lib).as_posix(): p for p in sorted(self.lib.rglob('*.dart'))}
        self.edges = {p: set() for p in self.files}
        self.exports = {p: set() for p in self.files}
        self.directives = {p: [] for p in self.files}
        self.part_owners = {}
        self.errors = []
        self.sources = {}
        self.part_declarations = {}
        self.part_of_declarations = {}
        self.library_names = {}
        named_parts = {}
        for name, path in self.files.items():
            source = path.read_text(encoding='utf-8')
            self.sources[name] = source
            stream = list(tokens(source))
            i = 0
            while i < len(stream):
                kind, value = stream[i]
                if kind != 'word' or value not in ('import', 'export', 'part', 'library'):
                    i += 1
                    continue
                directive = value
                i += 1
                if directive == 'part' and i < len(stream) and stream[i] == ('word', 'of'):
                    directive = 'part of'
                    i += 1
                body = []
                while i < len(stream) and stream[i] != ('symbol', ';'):
                    body.append(stream[i])
                    i += 1
                if directive == 'library':
                    self.library_names[''.join(v for _, v in body)] = name
                    continue
                if directive == 'part of' and body and body[0][0] != 'string':
                    named_parts[name] = ''.join(v for _, v in body)
                    continue
                # Only top-level strings are URIs. Strings inside if(...) are
                # comparison literals, not conditional branch targets.
                depth = 0
                uris = []
                for token_kind, value in body:
                    if (token_kind, value) == ('symbol', '('):
                        depth += 1
                    elif (token_kind, value) == ('symbol', ')'):
                        depth -= 1
                    elif token_kind == 'string' and depth == 0:
                        uris.append(value)
                for uri in uris:
                    target = self.resolve(name, uri)
                    if target is None:
                        continue
                    self.directives[name].append((directive, target))
                    if target not in self.files:
                        self.errors.append(f'{name} -> {directive} {uri} (unresolved local import)')
                    if directive == 'part':
                        self.part_declarations.setdefault(target, set()).add(name)
                        self.set_owner(target, name)
                    elif directive == 'part of':
                        self.part_of_declarations[name] = target
                        self.set_owner(name, target)
                    else:
                        self.edges[name].add(target)
                        if directive == 'export':
                            self.exports[name].add(target)
        for name, library in named_parts.items():
            owner = self.library_names.get(library)
            if owner is None:
                self.errors.append(f'{name}: unresolved named part owner {library}')
            else:
                self.part_of_declarations[name] = owner
                self.directives[name].append(('part of', owner))
                self.set_owner(name, owner)
        for part, owner in self.part_owners.items():
            if self.part_of_declarations.get(part) != owner or self.part_declarations.get(part) != {owner}:
                self.errors.append(f'{part}: missing reciprocal part/part of declaration for {owner}')
            if any(kind in ('import', 'export') for kind, _ in self.directives.get(part, [])):
                self.errors.append(f'{part}: part must not declare import/export directives')
        # Parts are one library; declarations are not an artificial self edge.
        for name in self.part_owners:
            self.owner(name)

    def resolve(self, name, uri):
        if uri.startswith('dart:'):
            return None
        if uri.startswith('package:'):
            if not uri.startswith('package:volward/'):
                return None
            path = self.lib / uri[len('package:volward/'):]
        elif ':' in uri:
            self.errors.append(f'{name}: unsupported local URI {uri}')
            return None
        else:
            path = self.files[name].parent / uri.replace('\\', '/')
        path = path.resolve()
        if not path.is_relative_to(self.lib):
            self.errors.append(f'{name}: URI escapes lib: {uri}')
            return None
        return path.relative_to(self.lib).as_posix()

    def set_owner(self, part, owner):
        previous = self.part_owners.get(part)
        if previous is not None and previous != owner:
            self.errors.append(f'{part}: conflicting part owners {previous} / {owner}')
        self.part_owners[part] = owner

    def owner(self, name):
        seen = set()
        while name in self.part_owners:
            if name in seen:
                self.errors.append(f'{name}: cyclic part ownership')
                break
            seen.add(name)
            name = self.part_owners[name]
        return name

    def collapsed(self):
        graph = {self.owner(n): set() for n in self.files}
        for source, targets in self.edges.items():
            owner = self.owner(source)
            for target in targets:
                if target in self.files:
                    graph[owner].add(self.owner(target))
        return graph

    def cycles(self):
        graph = self.collapsed()
        index, low, stack, active, result = {}, {}, [], set(), []

        def visit(node):
            index[node] = low[node] = len(index)
            stack.append(node)
            active.add(node)
            for dep in sorted(graph[node]):
                if dep not in index:
                    visit(dep)
                    low[node] = min(low[node], low[dep])
                elif dep in active:
                    low[node] = min(low[node], index[dep])
            if low[node] == index[node]:
                component = []
                while True:
                    dep = stack.pop()
                    active.remove(dep)
                    component.append(dep)
                    if dep == node:
                        break
                if len(component) > 1 or node in graph[node]:
                    result.append(sorted(component))

        for node in sorted(graph):
            if node not in index:
                visit(node)
        return sorted(result)

    def cycle_edges(self):
        graph = self.collapsed()
        return sorted(f'{a} -> {b}' for c in self.cycles() for a in c for b in graph[a] if b in c)

    def exposed(self, target):
        result, pending = set(), [target]
        while pending:
            node = pending.pop()
            if node in result:
                continue
            result.add(node)
            pending.extend(self.exports.get(node, ()))
        return result

    def export_only(self, name):
        stream = list(tokens(self.sources[name]))
        if not stream:
            return False
        while stream:
            if stream[0] != ('word', 'export'):
                return False
            try:
                end = stream.index(('symbol', ';'))
            except ValueError:
                return False
            stream = stream[end + 1:]
        return True
