#!/usr/bin/env python3
"""Check production module directions in volward-core, including root aliases.

This dependency lexer handles use trees and qualified paths, not Rust types.
Cfg(test) blocks are excluded; cfg-gated production branches are all checked.
"""
import argparse
import json
import re
import sys
from pathlib import Path

def code_tokens(source):
    result = []
    i = 0
    while i < len(source):
        if source.startswith('//', i):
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
        elif source[i] == '"' or re.match('r#*"', source[i:]):
            raw = re.match('r(#*)"', source[i:])
            if raw:
                delim = '"' + raw[1]
                i += len(raw[0])
                end = source.find(delim, i)
                i = len(source) if end < 0 else end + len(delim)
            else:
                i += 1
                while i < len(source):
                    if source[i] == '\\':
                        i += 2
                    elif source[i] == '"':
                        i += 1
                        break
                    else:
                        i += 1
            result.append('STRING')
        elif source[i] == "'" and re.match("'(?:\\\\.|[^'\\\\])'", source[i:]):
            i += len(re.match("'(?:\\\\.|[^'\\\\])'", source[i:])[0])
        else:
            match = re.match('r#[A-Za-z_][A-Za-z_0-9]*|[A-Za-z_][A-Za-z_0-9]*|::|\\S', source[i:])
            if match:
                result.append(match[0][2:] if match[0].startswith('r#') else match[0])
                i += len(match[0])
            else:
                i += 1
    return result

def without_tests(tokens):
    result = []
    i = 0
    while i < len(tokens):
        if tokens[i:i + 7] == ['#', '[', 'cfg', '(', 'test', ')', ']']:
            i += 7
            while i < len(tokens) and tokens[i] not in ('{', ';'):
                i += 1
            if i < len(tokens) and tokens[i] == '{':
                depth = 1
                i += 1
                while i < len(tokens) and depth:
                    depth += (tokens[i] == '{') - (tokens[i] == '}')
                    i += 1
            elif i < len(tokens):
                i += 1
        else:
            result.append(tokens[i])
            i += 1
    return result

def use_paths(tokens, aliases=False):
    """Expand nested use/re-export trees; alias names do not change origins."""

    def split(items):
        groups = []
        start = 0
        depth = 0
        for i, t in enumerate(items):
            depth += (t == '{') - (t == '}')
            if t == ',' and depth == 0:
                groups.append(items[start:i])
                start = i + 1
        groups.append(items[start:])
        return groups

    def expand(items, prefix=()):
        if not items:
            return []
        if '{' in items:
            start = items.index('{')
            end = len(items) - 1
            base = prefix + tuple((t for t in items[:start] if t != '::'))
            return [p for group in split(items[start + 1:end]) for p in expand(group, base)]
        alias = items[items.index('as') + 1] if 'as' in items else None
        if 'as' in items:
            items = items[:items.index('as')]
        path = prefix + tuple((t for t in items if t != '::'))
        return [(path, alias)] if aliases else [path]
    return expand(tokens)
ALLOWED = {'foundation': {'foundation'}, 'classification': {'foundation', 'classification', 'index'}, 'index': {'foundation', 'index'}, 'persistence': {'foundation', 'index', 'persistence'}, 'scan': {'foundation', 'classification', 'index', 'persistence', 'scan'}, 'deletion': {'foundation', 'classification', 'index', 'deletion'}, 'capabilities': {'foundation', 'classification', 'index', 'capabilities'}, 'ai': {'foundation', 'classification', 'index', 'persistence', 'ai'}}

def check_modules(root, domains):
    src = root / 'crates/volward-core/src'
    lib = (src / 'lib.rs').read_text()
    declarations = re.findall('(?:#\\[path\\s*=\\s*"([^"]+)"\\]\\s*)?(?:pub(?:\\([^)]*\\))?\\s+)?mod\\s+(\\w+)\\s*;', lib)
    files = {name: src / (path or name + '.rs') for path, name in declarations}
    errors = []
    registered = {p.resolve() for p in files.values()}
    for path in src.rglob('*.rs'):
        if path.name != 'lib.rs' and path.resolve() not in registered:
            errors.append(f'unregistered Rust core source: {path.relative_to(src)}')
    for path in registered:
        if not path.is_relative_to(src.resolve()):
            errors.append(f'Rust module path escapes core: {path}')
    for name in files:
        if name not in domains:
            errors.append(f'unmapped Rust core module: {name}')
    for name in domains:
        if name not in files:
            errors.append(f'missing declared Rust core module: {name}')
    if errors:
        return errors
    streams = {name: without_tests(code_tokens(path.read_text())) for name, path in files.items()}
    symbols = {}
    declared = {}
    for name, stream in streams.items():
        declared[name] = set()
        for i, t in enumerate(stream):
            if t == 'pub':
                j = i + 1
                if j < len(stream) and stream[j] == '(':
                    while j < len(stream) and stream[j] != ')':
                        j += 1
                    j += 1
                if j + 1 < len(stream) and stream[j] in {'struct', 'enum', 'trait', 'type', 'fn', 'const', 'static'}:
                    declared[name].add(stream[j + 1])
    lib_tokens = without_tests(code_tokens(lib))
    root_imports = []
    root_aliases = {}
    for i, t in enumerate(lib_tokens):
        if t != 'use':
            continue
        end = i + 1
        while end < len(lib_tokens) and lib_tokens[end] != ';':
            end += 1
        for path, alias in use_paths(lib_tokens[i + 1:end], aliases=True):
            root_imports.append((path, alias))
            if path and path[-1] == 'self':
                path = path[:-1]
            if alias:
                root_aliases[alias] = path

    def root_origin(path, seen=None):
        seen = set() if seen is None else seen
        while path and path[0] in {'crate', 'self'}:
            path = path[1:]
        if not path:
            return set()
        if path[0] in files:
            return {path[0]}
        if path[0] in root_aliases and path[0] not in seen:
            return root_origin(root_aliases[path[0]] + path[1:], seen | {path[0]})
        return set()
    for path, alias in root_imports:
        origins = root_origin(path)
        for origin in origins:
            if path[-1] == '*':
                for symbol in declared[origin]:
                    symbols.setdefault(symbol, set()).add(origin)
            else:
                symbols.setdefault(alias or path[-1], set()).add(origin)
    for name, stream in streams.items():
        dependencies = set()
        imports = []
        namespaces = {}
        for i, t in enumerate(stream):
            if t == 'use':
                end = i + 1
                while end < len(stream) and stream[end] != ';':
                    end += 1
                imports.extend(use_paths(stream[i + 1:end], aliases=True))
            if i + 4 < len(stream) and stream[i:i + 4] == ['extern', 'crate', 'self', 'as']:
                namespaces[stream[i + 4]] = ('crate',)
        for path, alias in imports:
            if path and path[-1] == 'self':
                path = path[:-1]
            if alias and path:
                namespaces[alias] = path

        def origins(path):
            seen = set()
            while path and path[0] in namespaces and (path[0] not in seen):
                seen.add(path[0])
                path = namespaces[path[0]] + path[1:]
            if len(path) < 2 or path[0] not in {'crate', 'super'}:
                return set()
            key = path[1]
            if key == '*':
                return set(files)
            return {key} if key in files else symbols.get(key, set())
        for path, _ in imports:
            dependencies.update(origins(path))
        for i, t in enumerate(stream):
            if stream[i + 1:i + 2] == ['::'] and i + 2 < len(stream):
                dependencies.update(origins((t, stream[i + 2])))
        for dep in dependencies:
            if domains[dep] not in ALLOWED[domains[name]]:
                errors.append(f'Rust domain violation: {name} ({domains[name]}) -> {dep} ({domains[dep]})')
    return sorted(set(errors))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', default='.')
    args = parser.parse_args()
    root = Path(args.root).resolve()
    try:
        domains = json.loads((root / 'scripts/architecture/rust-core-domains.json').read_text())
        if not isinstance(domains, dict) or any((not isinstance(k, str) or v not in ALLOWED for k, v in domains.items())):
            raise ValueError('invalid Rust module/domain policy')
        errors = check_modules(root, domains)
        if errors:
            for error in errors:
                print(error, file=sys.stderr)
            return 1
        print(f'Rust core modules: OK ({len(domains)} modules)')
        return 0
    except (OSError, ValueError, KeyError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 2
if __name__ == '__main__':
    sys.exit(main())
