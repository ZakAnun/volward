import tempfile
import unittest
from pathlib import Path
from check_rust_modules import check_modules

class ModuleTests(unittest.TestCase):

    def fixture(self, body, extra=''):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        src = root / 'crates/volward-core/src'
        src.mkdir(parents=True)
        (src / 'lib.rs').write_text('pub mod scan; pub mod analyzer; pub mod model; pub use analyzer::Analyzer; pub use model::*;')
        (src / 'scan.rs').write_text(body)
        (src / 'analyzer.rs').write_text('pub struct Analyzer;')
        (src / 'model.rs').write_text('pub struct Entry;' + extra)
        return (root, {'scan': 'scan', 'analyzer': 'capabilities', 'model': 'foundation'})

    def test_rejects_direct_and_root_reexport_upward_dependency(self):
        for body in ['use crate::analyzer::Analyzer;', 'use crate::{Analyzer};', 'type Bad = super::Analyzer;']:
            root, domains = self.fixture(body)
            self.assertTrue(check_modules(root, domains))

    def test_allows_stable_model_and_ignores_comments_strings_test_modules(self):
        root, domains = self.fixture('use crate::{Entry}; // crate::Analyzer\nconst TEXT: &str = "crate::Analyzer";\n#[cfg(test)] mod tests { use crate::Analyzer; }')
        self.assertEqual(check_modules(root, domains), [])

    def test_path_attributes_keep_domain_assignment_and_reexports(self):
        root, domains = self.fixture('use crate::Entry;')
        src = root / 'crates/volward-core/src'
        (src / 'scan').mkdir()
        (src / 'scan.rs').rename(src / 'scan/orchestrator.rs')
        p = src / 'lib.rs'
        p.write_text(p.read_text().replace('pub mod scan;', '#[path="scan/orchestrator.rs"] pub mod scan;'))
        self.assertEqual(check_modules(root, domains), [])

    def test_root_reexport_alias_does_not_hide_analyzer(self):
        root, domains = self.fixture('use crate::RenamedAnalyzer;')
        p = root / 'crates/volward-core/src/lib.rs'
        p.write_text(p.read_text() + ' pub use analyzer::Analyzer as RenamedAnalyzer;')
        self.assertTrue(check_modules(root, domains))

    def test_raw_module_identifier_cannot_hide_upward_dependency(self):
        root, domains = self.fixture('use crate::r#analyzer::Analyzer;')
        self.assertTrue(check_modules(root, domains))

    def test_root_wildcard_and_namespace_alias_cannot_hide_analyzer(self):
        for body in ['use crate::*; pub fn bad()->Analyzer { Analyzer }', 'use crate as root; use root::Analyzer;', 'use crate::{self as root}; type Bad = root::Analyzer;']:
            root, domains = self.fixture(body)
            self.assertTrue(check_modules(root, domains), body)

    def test_crate_self_and_restricted_root_exports_cannot_hide_analyzer(self):
        for export in ['pub use crate::analyzer::Analyzer as AnalyzerAlias;', 'pub use self::analyzer::Analyzer as AnalyzerAlias;', 'pub(crate) use analyzer::Analyzer as AnalyzerAlias;', 'use analyzer::Analyzer as AnalyzerAlias;']:
            root, domains = self.fixture('type Bad = crate::AnalyzerAlias;')
            p = root / 'crates/volward-core/src/lib.rs'
            p.write_text(p.read_text() + export)
            self.assertTrue(check_modules(root, domains), export)

    def test_unregistered_source_cannot_hide_dependencies(self):
        root, domains = self.fixture('use crate::Entry;')
        (root / 'crates/volward-core/src/hidden.rs').write_text('use crate::Analyzer;')
        self.assertTrue(check_modules(root, domains))

    def test_unmapped_module_fails_closed(self):
        root, domains = self.fixture('use crate::Entry;')
        del domains['scan']
        self.assertTrue(check_modules(root, domains))
if __name__ == '__main__':
    unittest.main()
