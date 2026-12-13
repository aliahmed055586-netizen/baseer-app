"""Offline checks: python test/check_localization.py (no SDK required)."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('duplicate translation key')
    return result


def catalog(language):
    path = ROOT / 'assets' / 'translations' / f'{language}.json'
    return json.loads(path.read_text(encoding='utf8'), object_pairs_hook=unique)


class LocalizationTests(unittest.TestCase):
    def test_same_keys_and_placeholders(self):
        arabic, english = catalog('ar'), catalog('en')
        self.assertEqual(arabic.keys(), english.keys())
        for key, text in arabic.items():
            self.assertTrue(text.strip(), key)
            self.assertEqual(sorted(re.findall(r'\{\w*\}', text)),
                             sorted(re.findall(r'\{\w*\}', english[key])), key)

    def test_static_and_numbered_help_keys(self):
        keys = set(catalog('ar'))
        for source in (ROOT / 'lib').rglob('*.dart'):
            for key in re.findall(r'''['"]([^'"\n$]+)['"]\.tr\(''', source.read_text(encoding='utf8')):
                self.assertIn(key, keys, str(source))
        for prefix, count in [('home_info_', 7), ('snap_nscribe_', 5)]:
            for i in range(1, count + 1):
                self.assertIn(f'{prefix}{i}', keys)


if __name__ == '__main__':
    unittest.main()
