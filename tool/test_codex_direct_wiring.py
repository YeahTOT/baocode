"""Architecture regression: production must not instantiate legacy OAuth."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class DirectOnlyWiringTest(unittest.TestCase):
    def test_desktop_cannot_construct_legacy_oauth_or_inject_it_into_proxy(self):
        runtime = (ROOT / 'lib/models/model_runtime_io.dart').read_text()
        self.assertNotIn('codex_accounts_io.dart', runtime)
        self.assertNotRegex(runtime, r'\bCodexAccounts\s*\(')
        self.assertNotRegex(runtime, r'codex:\s*_codex\b')

    def test_desktop_does_not_fetch_legacy_client_impersonation_version(self):
        main = (ROOT / 'lib/main.dart').read_text()
        self.assertNotIn('loadCodexVersion', main)


if __name__ == '__main__':
    unittest.main()
